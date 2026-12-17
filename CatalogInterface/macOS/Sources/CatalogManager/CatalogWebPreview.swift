import Foundation
import WebKit

struct WebPreviewParameter: Equatable, Sendable {
    let kind: String
    let name: String
    let boolValue: Bool
    let numberValue: Double
    let stringValue: String
    let fontAssetLabel: String?
    let fontFile: String?
}

struct WebPreviewConfiguration: Equatable, Sendable {
    let token: UUID
    let baseURL: URL
    let srcRelativePath: String
    let artboard: String?
    let stateMachine: String
    let gpu: Bool
    let isLayout: Bool
    let parameters: [WebPreviewParameter]
    let trigger: String?
}

enum WebPreviewCommand: Sendable {
    case setBool(name: String, value: Bool)
    case setNumber(name: String, value: Double)
    case fireTrigger(name: String)
}

@MainActor
final class CatalogWebPreviewView: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    let webView: WKWebView
    private var currentConfig: WebPreviewConfiguration?
    private var isPageLoaded = false
    private var pendingCommands: [WebPreviewCommand] = []
    var onError: ((String) -> Void)?

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        let contentController = config.userContentController
        let webView = WKWebView(frame: .zero, configuration: config)
        self.webView = webView
        super.init(frame: frameRect)
        contentController.add(self, name: "previewError")
        wantsLayer = true
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func update(configuration: WebPreviewConfiguration?) {
        guard configuration != currentConfig else { return }
        currentConfig = configuration
        pendingCommands.removeAll()
        isPageLoaded = false
        guard let configuration else {
            webView.loadHTMLString("", baseURL: nil)
            return
        }
        let html = Self.makeHTML(for: configuration)
        webView.loadHTMLString(html, baseURL: configuration.baseURL)
    }

    func send(_ command: WebPreviewCommand) {
        guard isPageLoaded else {
            pendingCommands.append(command)
            return
        }
        let js: String
        switch command {
        case .setBool(let name, let value):
            js = "window.catalogPreview && window.catalogPreview.setBool(\(Self.jsonString(name)), \(value ? "true" : "false"));"
        case .setNumber(let name, let value):
            js = "window.catalogPreview && window.catalogPreview.setNumber(\(Self.jsonString(name)), \(value));"
        case .fireTrigger(let name):
            js = "window.catalogPreview && window.catalogPreview.fireTrigger(\(Self.jsonString(name)));"
        }
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isPageLoaded = true
        let queued = pendingCommands
        pendingCommands.removeAll()
        for command in queued { send(command) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        onError?(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        onError?(error.localizedDescription)
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard message.name == "previewError", let text = message.body as? String else { return }
            onError?(text)
        }
    }

    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let json = String(data: data, encoding: .utf8),
              json.count >= 2 else {
            return "\"\""
        }
        return String(json.dropFirst().dropLast())
    }

    private static func makeHTML(for config: WebPreviewConfiguration) -> String {
        let fontMap = Dictionary(
            config.parameters.compactMap { p -> (String, String)? in
                guard p.kind == "font", let label = p.fontAssetLabel, let file = p.fontFile else { return nil }
                return (label, file)
            },
            uniquingKeysWith: { first, _ in first }
        )
        let imageDefault = config.parameters.first(where: { $0.kind == "img" })?.stringValue
        let fontJSON = (try? String(data: JSONSerialization.data(withJSONObject: fontMap), encoding: .utf8)) ?? "{}"
        let paramsArray: [[String: Any]] = config.parameters.map {
            [
                "kind": $0.kind,
                "name": $0.name,
                "boolValue": $0.boolValue,
                "numberValue": $0.numberValue,
                "stringValue": $0.stringValue,
            ]
        }
        let paramsJSON = (try? String(data: JSONSerialization.data(withJSONObject: paramsArray), encoding: .utf8)) ?? "[]"
        let artboardLine = config.artboard.map { "artboard: \(jsonString($0))," } ?? ""
        let smLine = config.stateMachine.isEmpty ? "" : "stateMachines: \(jsonString(config.stateMachine)),"
        let gpuLine = config.gpu ? "enableGPUCanvas: true," : ""
        let layoutLine = config.isLayout
            ? "layout: new rive.Layout({ fit: rive.Fit.Layout, alignment: rive.Alignment.Center }),"
            : "layout: new rive.Layout({ fit: rive.Fit.Contain, alignment: rive.Alignment.Center }),"
        let imageAssetLine = imageDefault.map { jsonString($0) } ?? "null"

        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
          html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: transparent; }
          canvas { display: block; width: 100%; height: 100%; }
          #status { position: fixed; inset: 0; display: none; align-items: center; justify-content: center;
                    color: #969696; font: 12px/1.4 -apple-system, sans-serif; text-align: center; padding: 12px; }
        </style>
        <script src="https://unpkg.com/@rive-app/webgl2"
                onerror="window.webkit?.messageHandlers?.previewError?.postMessage('Failed to load @rive-app/webgl2 from unpkg.com'); const s=document.getElementById('status'); if(s){s.style.display='flex'; s.textContent='Web engine unavailable (failed to load @rive-app/webgl2).';}"></script>
        </head>
        <body>
        <canvas id="preview_canvas"></canvas>
        <div id="status"></div>
        <script>
        (function() {
          if (typeof rive === "undefined") return;
          const canvas = document.getElementById("preview_canvas");
          const fontMap = \(fontJSON);
          const defaultImg = \(imageAssetLine);
          const params = \(paramsJSON);
          const stateMachineName = \(jsonString(config.stateMachine));
          let instance = null;

          function sizeCanvas() {
            const dpr = window.devicePixelRatio || 1;
            const rect = canvas.getBoundingClientRect();
            canvas.width = Math.max(1, Math.round(rect.width * dpr));
            canvas.height = Math.max(1, Math.round(rect.height * dpr));
            if (instance) instance.resizeDrawingSurfaceToCanvas();
          }
          sizeCanvas();
          new ResizeObserver(sizeCanvas).observe(canvas);

          instance = new rive.Rive({
            src: \(jsonString(config.baseURL.appendingPathComponent(config.srcRelativePath).absoluteString)),
            canvas: canvas,
            autoplay: true,
            autoBind: true,
            \(artboardLine)
            \(smLine)
            \(gpuLine)
            \(layoutLine)
            assetLoader: (asset) => {
              if (asset.isFont && fontMap[asset.name]) {
                fetch(\(jsonString(config.baseURL.appendingPathComponent("fonts").absoluteString + "/")) + encodeURIComponent(fontMap[asset.name]))
                  .then(r => r.arrayBuffer())
                  .then(buf => rive.decodeFont(new Uint8Array(buf)))
                  .then(font => { asset.setFont(font); font.unref(); })
                  .catch(err => window.webkit?.messageHandlers?.previewError?.postMessage("Font load failed: " + String(err)));
                return true;
              }
              if (asset.isImage && defaultImg) {
                fetch(\(jsonString(config.baseURL.appendingPathComponent("img").absoluteString + "/")) + encodeURIComponent(defaultImg))
                  .then(r => r.arrayBuffer())
                  .then(buf => rive.decodeImage(new Uint8Array(buf)))
                  .then(img => { asset.setRenderImage(img); img.unref(); })
                  .catch(err => window.webkit?.messageHandlers?.previewError?.postMessage("Image load failed: " + String(err)));
                return true;
              }
              return false;
            },
            onLoad: () => {
              sizeCanvas();
              const vmi = instance.viewModelInstance;
              if (vmi) {
                for (const p of params) {
                  try {
                    if (p.kind === "v_bol") { const prop = vmi.boolean(p.name); if (prop) prop.value = !!p.boolValue; }
                    else if (p.kind === "v_num") { const prop = vmi.number(p.name); if (prop) prop.value = Number(p.numberValue); }
                    else if (p.kind === "txt") { const prop = vmi.string(p.name); if (prop) prop.value = String(p.stringValue || ""); }
                    else if (p.kind === "enum") { const prop = vmi.enum(p.name); if (prop) prop.value = String(p.stringValue || ""); }
                    else if (p.kind === "img" && p.stringValue) {
                      const prop = vmi.image(p.name);
                      if (prop) {
                        fetch(\(jsonString(config.baseURL.appendingPathComponent("img").absoluteString + "/")) + encodeURIComponent(p.stringValue))
                          .then(r => r.arrayBuffer())
                          .then(buf => rive.decodeImage(new Uint8Array(buf)))
                          .then(img => { prop.value = img; img.unref(); });
                      }
                    }
                  } catch (e) {}
                }
              }
            },
            onLoadError: (err) => {
              let msg = err && (err.message || err.type || JSON.stringify(err)) || String(err);
              window.webkit?.messageHandlers?.previewError?.postMessage("Web preview load error: " + msg);
            }
          });

          window.catalogPreview = {
            setBool(name, value) {
              const vmi = instance && instance.viewModelInstance;
              const prop = vmi && vmi.boolean(name);
              if (prop) prop.value = !!value;
            },
            setNumber(name, value) {
              const vmi = instance && instance.viewModelInstance;
              const prop = vmi && vmi.number(name);
              if (prop) prop.value = Number(value);
            },
            fireTrigger(name) {
              const vmi = instance && instance.viewModelInstance;
              const vmTrigger = vmi && vmi.trigger(name);
              if (vmTrigger) { vmTrigger.trigger(); return; }
              if (instance && stateMachineName) {
                const inputs = instance.stateMachineInputs(stateMachineName);
                const smTrigger = inputs && inputs.find(i => i.name === name);
                if (smTrigger) smTrigger.fire();
              }
            }
          };
        })();
        </script>
        </body>
        </html>
        """
    }
}
