from pathlib import Path
import re
import shutil

from catalog_core import load_csv_rows


ROOT = Path(__file__).parent
CSV_FILE = ROOT / "_anim_list.csv"
RIV_DIR = ROOT / "riv"
OLD_DIR = ROOT / "riv_old"
PAGES_DIR = ROOT / "pages"
OLD_PAGES_DIR = ROOT / "pages_old"
PROJECT_DIR = Path("/Users/yuri/Library/CloudStorage/Dropbox/Settings/Rive_iOs/RiveTestApp/RiveTestApp")


def active_sources(csv_file):
	return {row["src"] for row in load_csv_rows(csv_file) if row["src"]}


def archive_old_pages(active_names):
	"""Archive inactive versioned animation pages, leaving other HTML untouched."""
	if not active_names:
		raise ValueError("Cannot archive pages with an empty animation catalog.")

	old_pages = []
	for page in PAGES_DIR.glob("*.html"):
		if page.is_symlink() or not page.is_file():
			continue
		source = page.stem.partition("--")[0]
		if (re.fullmatch(r".+_v\d+[a-zA-Z0-9]*", source, re.IGNORECASE)
				and page.stem not in active_names and source not in active_names):
			old_pages.append(page)

	for page in old_pages:
		if (OLD_PAGES_DIR / page.name).exists() or (OLD_PAGES_DIR / page.name).is_symlink():
			raise FileExistsError(f"Cannot archive {page.name}: destination already exists.")

	if old_pages:
		OLD_PAGES_DIR.mkdir(exist_ok=True)
		for page in old_pages:
			shutil.move(str(page), OLD_PAGES_DIR / page.name)


def main():
	active_names = active_sources(CSV_FILE)
	archive_old_pages(active_names)
	OLD_DIR.mkdir(exist_ok=True)

	for riv_file in RIV_DIR.glob("*.riv"):
		active_name = riv_file.stem.removesuffix("_preview")
		if active_name not in active_names:
			shutil.move(str(riv_file), OLD_DIR / riv_file.name)

	shutil.copy2(CSV_FILE, PROJECT_DIR / CSV_FILE.name)

	project_riv_dir = PROJECT_DIR / "riv"
	if project_riv_dir.exists():
		shutil.rmtree(project_riv_dir)
	shutil.copytree(RIV_DIR, project_riv_dir)
	print("Sync completed successfully.")


if __name__ == "__main__":
	main()
