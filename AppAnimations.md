# Rive-анимации в приложении

Срез ветки `feature/rive-sdk-6.30.1` (от `develop` 01.12.2026).

- В приложение входят **63 `.riv`** (≈ 17.4 МБ), уникальных имён 62: `08_Particles_v2` лежит и в WIOSUIKit, и в Onboarding.
- Ещё **5** лежат только в `WelltoryDemo` и в приложение не попадают.
- Удалённые `.riv` приходят из конфига промо-баннеров.
- Каждое имя из кода есть в репозитории файлом, и почти каждый файл используется в коде: два исключения — в разделе «В бандле, но в приложении не показываются».

Колонка «Данные» — что приложение пишет в файл: числа, строки, enum, списки, картинки, триггеры. «—» значит, что анимация просто играет.

## Today

| Файл | Где | Данные | Условие показа |
| --- | --- | --- | --- |
| `14_BatteryWidget_v6` | Виджет батареи | `BatteryPercentFrom/To`, `Trigger 1` | Есть данные батареи |
| `09_sleeplake_widget_v6` | Виджет сна | `LakeSize` = скор сна, `NoAnimation`, `Trigger 1` | Состояние «нет паттерна» |
| `49_experimentprogressbar_v4` | Большой виджет Self Discovery | `percent`, `text`, `time`, `timeLeft` каждую секунду | Исследование идёт, не просрочено |
| `10_GodRay_Pack_p3_v4` | Magic Glory, луч на wellness | `Flip`, `Trigger 1` | Нулевой день, не RU, конфиг `magicGloryWidgetOrder` |
| `10_GodRay_Pack_p1_v2` | Magic Glory, луч на остальные виджеты | `Flip`, `Trigger 1` | То же |
| `77_chartmatrix_v8` | Chronic: матрица предикторов | пустой VM, список `rows` (`name`, `values`), `days`, `dates`, `rowHeight`, `tapIndex`; тап по строке (`tap`) | Chronic-юзер с профилем и логом |
| `77_migrainelog_v3` | Chronic: лог состояния | `tenScale`, `row1`, `rowName1`, `days`, `dates`; тапы по дням `trigger1…7` | То же |
| удалённый `.riv` | Промо-баннер `main` | — | Конфиг баннера с `riveData` |
| удалённый `.riv` / `bannercarepocket` | Care-баннер «книжка» `care_dashboard` | `text1`, `text2`, `start`; шрифты NovemberLC по ссылке | Care eligible + конфиг |

## Инсайты (колода на Today)

| Файл | Инсайт | Данные |
| --- | --- | --- |
| `80_heartzones_v1` | Активность: зоны пульса | `which` = макс. зона за сегодня, `start` |
| `81_rainbowbird_v2` | Активность | — |
| `71_sleeptubes_v5` | Потребность и режим сна | `height1..4`, `green1..4`, `lightGreen1..4`, `orange1..4`, `lightWhite1..4` по пресету, `start` |
| `75_awakesclock_v3` | Время пробуждения | `state`, `hours`, `minutes` |
| `74_fanlake_v3` | Стресс утром | `stressPercent` |
| `73_stressliquidformat_v2` | Минуты стресса | `percentFrom`, `percentTo` |
| `64_stressinsight_v3` | Анализ давления | `percent` |
| `82_carecorner_v3` | Care-уголок поверх визуала | — |
| `77_chartmatrix_v8` | Chronic baseline (без тапов) | как на Today |
| `52_tagfire_v4` | Tag bank: главный стрессор | `tag` = имя тега |
| `52_tagvessels_v3` | Tag bank: стрессор растёт / падает | — |
| `52_tagclouds_v4` | Tag bank: главное восстановление | `tag` |
| `52_tagliquid_v3` | Tag bank: самое эффективное восстановление | `tag` |
| `53_insightcardclock_v4` | Tag bank: время суток стресса | `hours`, `minutes`, сектора часов — пока заглушки, маппинг не определён продуктом |
| `52_tagsnumber_v3` | Tag bank: веха по числу тегов (один раз) | `tagsNumber` |

## Деталки

| Файл | Где | Данные |
| --- | --- | --- |
| `13_BatteryReport_v16` | Battery: шапка-таймлайн (пресет «последние 7») | числа, строки, `12h`, список `BarList`, `Trigger 1`; **единственная с тачем** (`.riveInteractive()`) |
| `09_sleeplake_v11` | Sleep: шапка «нет паттерна» | `LakeSize`, `NoAnimation`, `Trigger 1` |
| `27_stresscontainer_v3` | Pressure/Stress: минуты стресса, период «последнее» | `PercentFrom/To`, `Trigger 1` |
| `50_stress_liquid_v3` | Tag bank: стресс-эпизод (артборд `stress`) | `percentFrom/To`, `Trigger` |
| `50_energy_liquid_v3` | Tag bank: эпизод отдыха (артборд `energy`) | `percentFrom/To`, `Trigger` |
| `51_glints_v3` | Tag bank: шапка-донат, подтверждение сохранения тега | — |
| `19_keyhole_v7` | Замок на деталках (Sleep, Activity, Health, Measurement, Pressure, Battery, Workout, BloodPressure) | картинка `MagicImage`, `Trigger 1` |
| `39_godraycomment_v6` | Subjective editor: подсказка над комментарием | `flip`, `Trigger 1` |
| `66_dictationbutton2_v1` | Кнопка микрофона (Subjective editor, SubjectiveInput) | `pressed` |
| `Particles_v1` | Trial-оверлей (Activity, Measurement, Pressure, BloodPressure) | — |
| `77_migrainechartmini_v1` | Chronic-эпизод: карточка «N/3 сдвинуто» | `state1..3`, `name1..3` |
| удалённый `.riv` / `bannercarepocket` | Chronic-эпизод: Care-книжка `care_footer_book` | `text1`, `text2`, `start` |
| удалённый `.riv` / `bannercarehand` | Chronic-эпизод: Care sticky-кнопка | `buttonText` |

## Онбординг

| Файл | Экран | Данные |
| --- | --- | --- |
| `90_watchfloat_v2` | AH intro | — |
| `10_GodRay_v4` | GDPR consent (артборд `Ray2`) | `Trigger 1` |
| `89_energydrain_v1` | Warm-up: patterns | — |
| `88_datasafe_v3` | Warm-up: privacy | — |
| `87_allowaccess2_v5` | AH permission sheet, iOS 27+ | `secondScreen`, enum `language` |
| `33_healthdataaccess_v6` | AH permission sheet и старая инструкция AH, iOS < 27 (артборд по языку) | — |
| `17_LaborEffect_v5` | Сбор данных; вернувшийся юзер (артборд `main` / `mainEsp`) | `Trigger 1` |
| `08_LightRay_v2` | Барон: exploring | — |
| `29_plustuktuk_v2` | Барон: вопрос «сердце колотится» | — |
| `38_stressvessels_v3` | Барон: stress explanation | — |
| `23_stressfanplus_v6` | Overview: summary | — |
| `22_batteryliquid_v4` | Overview: stress level (лежит в `Welltory/Assets`) | `Percent` 0 → 100, `Trigger 1` |
| `08_ActivityRecovery_v5` | Overview: timeline (артборды recovery/activity + Esp) | — |
| `37_stresscalendar_v12` | Stress calendar | `daysAmount`, `delay`, `percentToData` |
| `35_scatterpluses_v4` | Stress summary | — |
| `34_cometpluses2_v6` | Energy cycle | — |
| `28_cometpluses_v5` | Energy cycle break | `impact` |
| `08_Particles_v2` | Фоны со звёздами: consent, marketing consent, notifications, medical agreement, AH reconnect, profile popup, outro; в WIOSUIKit — ручной замер, старый онбординг, экраны запуска Self Discovery | — |

## Остальное

| Файл | Где | Данные |
| --- | --- | --- |
| `36_PaywallWave_v17` | Пэйвол stress (конфиг `isStressMinutesPaywallEnable`) | `rotation` (всегда 0) |
| `59_paymentcomplete_v4` | Экран успешной покупки | — |
| `03_loaders_v5` | Лоадер Care-таба (артборд `CircleLoader`) | `Trigger 1` |
| `River` | Плеер Sleep Flow | — |
| `journaldetailshine` | Журнал: блик на первой записи HRV / давления | — |
| `10_GodRay_Small_v2` | Журнал: подсказка календаря (один раз) | `Trigger 1` |
| `83_trackersetting_v1` | Survey results: отказ от трекера | `mode` (мигрень 0 / креш 1) |
| `48_stressbatterygraph_v11` | Self Discovery: итоги | `counter`, `bar1..5`, `stressStart/Now`, `timeBefore/After`, `duration` |

## В бандле, но в приложении не показываются

| Файл | Почему | Размер |
| --- | --- | --- |
| `08_Welcome_v3` | `WelcomeView` вызывается только из превью | 904 КБ |
| `46_dictationbutton_v7` | В `TodayScreenAccessoryView` всегда `isPulsing: false` | 16 КБ |

Только в `WelltoryDemo` (в приложение не входят): `EyeNew_v5`, `PulseWave_transparent_cut`, `PulseWave_transparent_full_circle`, `PulseWave_transparent_layout_center`, `PulseWave_transp_layout-center_full-circle_v6`.


08_ActivityRecovery_v6 -- NovemberLC-Bold
13_BatteryReport_v19 -- NovemberLC-Regular,NovemberLC-Bold
14_BatteryWidget_v8
17_LaborEffect_v6 -- NovemberLC-Bold
48_stressbatterygraph_v12 -- NovemberLC-Regular,NovemberLC-Bold
49_experimentprogressbar_v5 -- NovemberLC-Regular,NovemberLC-Bold
52_tagclouds_v5 -- NovemberLC-Bold
52_tagfire_v5 -- NovemberLC-Bold
52_tagliquid_v4 -- NovemberLC-Bold
52_tagsnumber_v4 -- NovemberLC-Bold,NovemberLC-Heavy
77_chartmatrix_v9 -- NovemberLC-Regular
77_migrainechartmini_v2 -- NovemberLC-Regular
77_migrainelog_v4 -- NovemberLC-Regular,NovemberLC-Bold
