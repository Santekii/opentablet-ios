# OpenTablet для iOS

[![CI](https://github.com/Santekii/opentablet-ios/actions/workflows/ci.yml/badge.svg)](https://github.com/Santekii/opentablet-ios/actions/workflows/ci.yml)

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
