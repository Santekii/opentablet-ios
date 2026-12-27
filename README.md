# OpenTablet для iOS

[![Wacom osu! IPA](https://github.com/Santekii/opentablet-ios/actions/workflows/ios-wacom.yml/badge.svg)](https://github.com/Santekii/opentablet-ios/actions/workflows/ios-wacom.yml)
[![CI](https://github.com/Santekii/opentablet-ios/actions/workflows/ci.yml/badge.svg)](https://github.com/Santekii/opentablet-ios/actions/workflows/ci.yml)

Репозиторий: <https://github.com/Santekii/opentablet-ios>

Здесь два проекта:

1. **osu! + Wacom CTL-672 на iOS 27 через TrollStore27** — готовый IPA osu!lazer с USB-планшетом, подключённым напрямую к iPhone (актуальная часть, описание сразу ниже).
2. **OpenTablet** — отдельное SwiftUI-приложение (порт OpenTabletDriver: зоны, ориентации, UDP-мост), с которого начинался репозиторий; описание в конце.

---

## osu! + Wacom CTL-672 на iPhone (iOS 27.1 / 27.2, TrollStore27)

Готовый IPA osu!lazer для iOS, в котором планшет Wacom CTL-672 работает **напрямую от iPhone** (Lightning → USB camera adapter), без ПК во время игры и без джейлбрейка.

- **Что делает:** перо двигает обычный курсор мыши (абсолютные координаты), касание кончиком пера = нажатие **левой кнопки мыши** (`MouseButton.Left`), поднятие пера = отпускание. Давление не используется. Касание пальцем продолжает работать как обычный тач.
- **Как устроено:** в ppy/osu (закреплённый коммит `fbbb469a`, версия `2026.1223.1-lazer`) подменяется `osu.iOS/AppDelegate.cs` — теперь он создаёт `OsuIOSGameHost : IOSGameHost`, который добавляет в список input-хендлеров `WacomTabletHandler` (перед стандартным `MouseHandler`; `OpenTabletDriverHandler` убирается — демона на iOS нет). Хендлер через приватный `IOHIDManager` (IOKit) читает HID-репорты CTL-672 (report ID `0x02`: status, X, Y, pressure — тот же протокол, что у Linux `wacom_bpt_pen` и OpenTabletDriver), маппит координаты на `ClientSize` окна и кладёт в `PendingInputs` `MousePositionAbsoluteInput` + `MouseButtonInput`.
- **Почему только TrollStore:** iOS не даёт обычному приложению доступ к USB HID-устройствам (CTL-672 — не MFi) и инъекцию ввода в чужой процесс; здесь osu! сам и есть модифицированный клиент, а доступ к HID требует приватных entitlements (`com.apple.private.hid.client.manager`, `com.apple.hid.manager.user-access-*`, `platform-application`, `com.apple.private.security.no-sandbox` + `AppDataContainers`, `iokit-user-client-class`). Обычная подпись через Sideloadly/AltStore (free/paid Apple ID) такие entitlements не выдаёт — с ней планшет просто не увидится. TrollStore ставит IPA с любыми entitlements (CoreTrust bypass); на iOS 26.6.1 (23G82) и 27.0 RC–27.x для этого есть [TrollInstallerX27](https://github.com/youssryeldmasy59-ops/TrollStore27).

### Что нужно

- iPhone с iOS 27.1/27.2. У 13 mini разъём Lightning — нужен **Lightning → USB camera adapter** (желательно с дополнительным питанием / powered-хаб: планшет потребляет токен, без питания iPhone может не выдать порт или быстро разрядиться). Для USB-C iPhone хватит обычного адаптера/хаба.
- Wacom CTL-672 (One by Wacom Medium). VID/PID по умолчанию `1386:891` (`0x056A:0x037B`).
- TrollStore27 (ставится один раз, см. ниже).

### Шаг 1. TrollStore27 (один раз)

1. Скачай `TrollInstallerX27.ipa` из артефакта `TrollStore27-ios27` форка [youssryeldmasy59-ops/TrollStore27](https://github.com/youssryeldmasy59-ops/TrollStore27) (ветка `ios27`, Actions run [50754607976](https://github.com/youssryeldmasy59-ops/TrollStore27/actions/runs/50754607976)) или собери сам из этой ветки.
2. Установи его на iPhone через Sideloadly / AltStore / SideStore, подписав своим Apple ID как обычный sideload (на этом шаге приватные entitlements не нужны).
3. Открой TrollInstallerX на iPhone → **Install TrollStore**. Он поставит TrollStore и зарегистрируется как persistence helper. Если после перезагрузки или сброса кэша иконок TrollStore или поставленные через него приложения перестали запускаться — открой хелпер и нажми «Refresh App Registrations» (см. README TrollStore).

### Шаг 2. IPA osu! с Wacom

1. Скачай артефакт **`osu-wacom-ios27-ipa`** из последнего успешного запуска workflow [ios-wacom.yml](https://github.com/Santekii/opentablet-ios/actions/workflows/ios-wacom.yml) (нужен вход в GitHub; внутри `osu-wacom-2026.1223.1-lazer.ipa`).
2. Удали с iPhone App Store-версию osu! (тот же bundle id `sh.ppy.osulazer` — иначе TrollStore не поставит поверх).
3. Открой скачанный `.ipa` в TrollStore (Файлы → «Поделиться» → TrollStore, либо TrollStore → «+» → выбрать файл) и нажми Install.
   - IPA уже подписан `ldid -S` с нашими entitlements (`ios-overlay/osu.iOS/Entitlements.plist`); TrollStore при установке считывает entitlements из главного бинарника и сохраняет их при переподписи.
   - Если после установки иконка есть, но приложение не запускается — чаще всего это либо сброшенный кэш иконок (лечится «Refresh App Registrations»), либо проблема с HID-entitlements/IOHIDManager на конкретной сборке iOS 27 (см. «Диагностика»; на живом устройстве я это проверить не могу).
4. Воткни адаптер с планшетом и запусти osu!.

### Настройка: `wacom-tablet.json`

При первом запуске хендлер сам создаёт в `Documents`:

- `wacom-tablet.json` — настройки (правь и сохраняй; применяется на лету за ~0.5 с, перезапуск не нужен);
- `wacom-tablet-status.json` — снимок состояния (обновляется примерно раз в 2 с и при изменениях);
- `wacom-tablet-log.txt` — важные сообщения `[hid]`/`[wacom]` (до 128 КБ, потом начинается заново).

Где лежит `Documents`: **Файлы → На моём iPhone → osu!** (включены `UIFileSharingEnabled` и `LSSupportsOpeningDocumentsInPlace`). Редактировать json можно любым текстовым редактором на iPhone (Файлы → «Поделиться» → редактор) или с компьютера (Apple Devices / Finder → приложение osu! → Documents). Комментарии `//`, висячие запятые, регистр ключей и числа в кавычках разрешены (JSONC-режим). Если в файле ошибка — она попадёт в `configError` и `wacom-tablet-log.txt`, а игра продолжит работать со старыми настройками.

```jsonc
{
  "enabled": true,          // false — выключить планшет (тач остаётся работать)
  "vendorId": 1386,         // 0x056A Wacom
  "productId": 891,         // 0x037B CTL-672
  "rotation": 0,            // поворот планшета по часовой стрелке: 0 / 90 / 180 / 270 (можно любое число градусов)
  "tabletArea": {           // активная зона планшета в мм; x,y — центр от левого верхнего угла родной области 216x135 мм
    "x": 108, "y": 67.5, "width": 216, "height": 135
  },
  "outputArea": {           // куда маппить: доли (0..1) от текущего окна игры; x,y — центр, width,height — размер
    "x": 0.5, "y": 0.5, "width": 1, "height": 1
  }
}
```

- `rotation` — на сколько градусов ты физически повернул планшет по часовой стрелке относительно его «родного» положения (ландшафт 216×135, верх — длинная сторона). Пример: телефон в ландшафте, планшет лежит перед тобой как обычно → `0`; повернул планшет на 90° по часовой (верх планшета смотрит вправо) → `90`; вверх ногами → `180`; против часовой → `270`. Всё, что отдаёт планшет (включая `tabletArea`), поворачивается вместе с ним. Маппинг всегда идёт в текущее окно игры, так что при смене ориентации экрана (osu! сам поворачивает меню/игру) курсор остаётся привязан к окну.
- `tabletArea` — зона в мм на родной поверхности 216×135. `x,y` — центр зоны (0..216 от левого края, 0..135 от верхнего), `width/height` — размер (минимум 1 мм; зона автоматически вписывается в 216×135). Вся зона растягивается на `outputArea`.
- `outputArea` — доли окна. `width/height` в [0.01, 1], `x/y` — центр (не может выйти за границы так, чтобы зона вылезала за окно). Примеры: весь экран — `{0.5, 0.5, 1, 1}`; квадрат 0.6×0.6 по центру — `{0.5, 0.5, 0.6, 0.6}`; левая половина — `{0.25, 0.5, 0.5, 1}`.
- `enabled: false` — выключить планшет без перезапуска (тач работает); `vendorId`/`productId` — можно поменять, если попадётся другой Wacom с тем же протоколом (report id `0x02`).

Пример: планшет повёрнут на 90° по часовой, используется центральный квадрат 135×135 мм, на весь экран:

```jsonc
{
  "rotation": 90,
  "tabletArea": { "x": 108, "y": 67.5, "width": 135, "height": 135 },
  "outputArea": { "x": 0.5, "y": 0.5, "width": 1, "height": 1 }
}
```

### Диагностика

- `wacom-tablet-status.json`: `deviceConnected` (IOHIDManager нашёл устройство и открыл его), `hidRunning`, `hidError`, `devices[]` (`Product`, VID/PID, `UsagePage/Usage`, `MaxInputReportSize`, `openResult` — `0` = устройство открыто), `configError`/`configWarnings`, `reportsParsedByNative`/`reportsSeen` (идут ли HID-репорты), `reportsMapped` (растёт, только когда окно активно), `penInProximity`, `tipHeld`, `pressCount`, `lastRawX/Y`, `lastMappedX/Y`, `windowWidth/Height`, `windowActive`.
- `wacom-tablet-log.txt`: последние важные сообщения (`[hid] device matched: "Wacom ..." ... openResult=0x00000000`, `[hid] listening...`, `[wacom] config loaded...`, ошибки конфига).
- Если не работает:
  1. `deviceConnected: false`, `devices: []` — планшет не виден: проверь адаптер/питание/кабель, выдерни-воткни; в логе не появится `device matched`.
  2. `devices` есть, но `openResult != 0` или `hidError` — iOS не дала открыть HID (entitlements не применились или IOHIDManager недоступен на этой версии iOS). Убедись, что IPA установлен именно через TrollStore, а не через AltStore/Sideloadly.
  3. `deviceConnected: true`, `reportsSeen` не растёт — репорты не приходят (не сработал feature-report `0x02 0x02` или устройство не отдаёт input reports). Попробуй переподключить планшет при запущенной игре.
  4. `reportsSeen` растёт, `reportsMapped` — нет и `windowActive: false` — окно не активно; верни osu! на передний план.
  5. Курсор двигается, но не туда — поправь `rotation`/`tabletArea`. Сверить можно по `lastRawX/Y` (сырые единицы 1/100 мм: 0..21600 × 0..13500) и `lastMappedX/Y` (пиксели окна).

### Сборка из исходников

Workflow [`.github/workflows/ios-wacom.yml`](.github/workflows/ios-wacom.yml) (GitHub Actions, раннер `macos-26-intel`, Xcode 26.6):

1. чекаутит `ppy/osu` на закреплённый коммит `fbbb469a0f91864804a1bd2b1f39a03b020a8add` (`2026.1223.1-lazer`);
2. накатывает `ios-overlay/` скриптом `ios-overlay/apply.sh` (заменяет `osu.iOS/AppDelegate.cs`, `Info.plist`, `Entitlements.plist`, `osu.iOS.csproj`, добавляет `OsuIOSGameHost.cs` и `WacomTablet/*`);
3. гоняет `tests/WacomLogicTests` (парсер репортов, конфиг, маппер — `dotnet run --project tests/WacomLogicTests`);
4. ставит .NET SDK 10.0.100 + workload-сет `ios 10.0.112` (Microsoft.iOS 26.5.10318, рассчитан на Xcode 26.6), выбирает Xcode 26.6 и собирает `dotnet publish osu.iOS/osu.iOS.csproj -c Release -f net10.0-ios -r ios-arm64 -p:Version=2026.1223.1-lazer -p:EnableCodeSigning=false -p:BuildIpa=true` (`ppy.osu.Framework.iOS` сам собран под `net10.0-ios26.0`, SDK 27 для сборки не нужен);
5. распаковывает IPA, качает закреплённый по SHA-256 `ldid` из релиза `ProcursusTeam/ldid` (`v2.1.5-procursus8`), подписывает главный бинарник `ldid -S ios-overlay/osu.iOS/Entitlements.plist`, проверяет, что entitlements внутри, запаковывает `osu-wacom-2026.1223.1-lazer.ipa` и заливает артефактом `osu-wacom-ios27-ipa` (хранится 90 дней); если шаг после сборки падает, недоподписанный IPA из `dotnet publish` всё равно сохраняется артефактом `osu-wacom-ios27-ipa-unsigned`.

Проверить логику можно на любой ОС: `dotnet run --project tests/WacomLogicTests -c Release`. Для сборки IPA нужен macOS с Xcode 26.6 и .NET 10 (workload-сет `ios 10.0.112`) — проще всего запушить изменения в `ios-overlay/**` или нажать Run workflow у `ios-wacom.yml`.

Файлы оверлея:

```
ios-overlay/apply.sh
ios-overlay/osu.iOS/
  AppDelegate.cs          # копия GameApplicationDelegate, создаёт OsuIOSGameHost
  OsuIOSGameHost.cs       # IOSGameHost + WacomTabletHandler перед MouseHandler, без OpenTabletDriverHandler
  Entitlements.plist      # HID/IOKit entitlements для ldid/TrollStore
  Info.plist              # + LSSupportsOpeningDocumentsInPlace
  osu.iOS.csproj          # + AllowUnsafeBlocks
  WacomTablet/
    WacomConfig.cs        # конфиг + нормализация
    WacomReportParser.cs  # разбор HID-репорта CTL-672 (report id 0x02)
    WacomMapper.cs        # мм -> поворот -> outputArea окна
    WacomHid.cs           # IOKit/CF interop, IOHIDManager, feature report 0x02 0x02
    WacomTabletHandler.cs # InputHandler: PendingInputs, hot-reload, статус/лог
tests/WacomLogicTests/
```

### Честные оговорки

- **На живом iPhone не проверено.** У меня нет устройства с iOS 27: сборка, линковка и подпись проверяются в CI, логика — тестами, а поведение IOHIDManager с внешним Wacom под TrollStore27 на iOS 27.1/27.2 надо проверять на устройстве (статус-файл и лог подскажут, где затык).
- **TrollStore27 — сторонний форк.** Официальный TrollStore поддерживает до iOS 17.0 / 26.6.1; для 27.x используется форк `youssryeldmasy59-ops/TrollStore27` (CoreTrust bypass). Всё зависит от того, не закрыла ли Apple дыру в твоей сборке 27.x; если не сработают TrollInstallerX или сохранение entitlements — других путей без джейлбрейка/эксплойта нет.
- **Sideloadly/AltStore с обычной подписью не подойдут для самого osu!-IPA:** без приватных HID-entitlements планшет не увидеть (ограничение iOS, а не сборки). Они нужны только чтобы один раз поставить TrollInstallerX27.
- osu! здесь — модифицированный клиент lazer (меню, игра и онлайн работают как обычно, но это неофициальная сборка — используй на свой страх и риск).
- При сворачивании приложения или отключении планшета зажатая левая кнопка отпускается автоматически.
- App Store-версия osu! и эта сборка используют один bundle id — одновременно их не поставить; данные старой версии не переносятся.
- Если Apple выпустит обновление iOS, закрывающее CoreTrust-баг, не обновляйся, пока не выйдет новый TrollStore27.

---

## OpenTablet — отдельное приложение

Порт [OpenTabletDriver](https://opentabletdriver.net) на iPhone/iPad — маппинг графического
планшета на экран с **настраиваемыми зонами** и **нормальными ориентациями**.
Заточен под **iPhone 13 mini** (360×780 pt, вырез + home indicator), но работает на всём,
где есть SwiftUI. Build `672`, UDP-порт моста по умолчанию — `6720`.

Репозиторий: <https://github.com/Santekii/opentablet-ios>

## Что внутри

| Слой | Файлы | Что делает |
|---|---|---|
| Модели | `Models/` | Отчёты планшета, профили с зонами (Codable JSON), настройки |
| Ввод | `Input/` | Транспорты: USB HID через External Accessory, UDP-мост, симуляция; декодеры Huion/XP-Pen/Gaomon/Wacom + эвристика; EMA-сглаживание; калибровка области по 4 углам (билинейная интерполяция) |
| Маппинг | `Mapping/` | `OrientationManager` — согласование «верха» планшета и экрана при поворотах; `ZoneMapper` — зоны, повороты 0/90/180/270°, отражения, абсолютный/относительный режимы, коррекция пропорций |
| UI | `UI/` | Холст со штрихами по давлению, редактор зон (drag/resize/presets), экран устройства с живыми координатами, настройки |
| Тесты | `OpenTabletTests/` | Повороты/отражения/зоны/калибровка/декодеры/ориентации |

## Ориентации — как чинятся

Проблема: телефон повернули в ландшафт, а маппинг остался «портретным» — штрих уезжает на 90°.
Решение: `OrientationManager` следит за `UIDevice.orientation` и `interfaceOrientation` окна
и выдаёт **шаги поворота** (0–3 × 90°), которые `ZoneMapper` применяет ко всему маппингу
до поиска зоны. Режимы:

- **Следить за телефоном** — маппинг вращается вместе с экраном;
- **Фикс (портрет)** — телефон можно крутить, маппинг остаётся портретным;
- **Сдвиг поворота 0/90/180/270°** — ручной доворот, если у конкретного планшета
  «верх» определился наоборот.

Safe area (вырез 13 mini и индикатор) учитывается через `safeScreenBounds()` —
зоны маппятся в рабочую область, а не под вырез.

## Зоны

Как display mapping в OTD: у каждой зоны есть **sourceRect** (участок планшета)
и **targetRect** (участок экрана), поворот, отражения, режим вывода и чувствительность.
Пресеты: весь экран, сплит лево/право, 4 квадранта, «центр → весь экран»
(уменьшенная область). Зоны перетаскиваются и масштабируются прямо в редакторе,
профили сохраняются в `Documents/profiles.json`.

## Подключение планшета

1. **USB** — планшет через Lightning-адаптер (лучше с питанием; 13 mini — Lightning).
   Приложение открывает EASession по любому протоколу, который заявляет аксессуар
   (список приоритетных — в `project.yml`). В «Устройство» → источник «USB».
2. **UDP-мост** — ESP32 или ПК с OpenTabletDriver шлёт датаграммы на порт 6720:

   ```json
   {"x":0.5,"y":0.5,"p":0.8,"tip":true,"eraser":false}
   ```

   координаты и давление — 0...1. Можно слать и сырые HID-байты — декодер разберёт сам.
3. **Симуляция** — генератор точки (фигура Лиссажу) для проверки зон без железа.

Калибровка области: «Устройство» → «Захватить активную область» → ведёте пером по
всем 4 углам планшета → стоп. Сырые координаты дигитайзера мапятся в активную область.

## Сборка IPA (нужен Mac + Xcode 15+)

```bash
brew install xcodegen

# Просто сгенерировать проект и собрать в симуляторе:
make generate build test

# Собрать IPA (автоматическая подпись):
./build.sh

# С командой разработчика и manual-подписью:
./build.sh --team 9A2B3C4D5E --identity "Apple Distribution: Your Name (TEAMID)" --method enterprise
```

Готовый файл — `build/OpenTablet.ipa`. Установка на устройство:
`xcrun devicectl install` / Apple Configurator / Sideloadly / altstore-совместимый IPA.

## Структура

```
project.yml                  # спецификация XcodeGen
build.sh / Makefile          # сборка IPA и симуляторная сборка
OpenTablet/
  App/OpenTabletApp.swift    # @main, DI через environmentObject
  OpenTablet.entitlements
  Models/TabletReport.swift  # отчёт, состояние подключения, источник ввода
  Models/MappingProfile.swift# зоны, пресеты, ProfileStore (JSON)
  Models/AppSettings.swift   # UserDefaults-настройки
  Input/TabletTransport.swift# Accessory / UDP-мост / симуляция
  Input/HIDReportDecoder.swift# декодеры + роутер по VID/PID
  Input/TabletInputManager.swift # пайплайн + калибровка (билинейная)
  Mapping/OrientationManager.swift # ориентации → шаги поворота, safe area
  Mapping/ZoneMapper.swift   # зоны, относительный режим, коррекция пропорций
  UI/…                       # RootView, CanvasView, ZoneEditorView, DeviceView, SettingsView
OpenTabletTests/             # unit-тесты маппинга и ориентаций
```
