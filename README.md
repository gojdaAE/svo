# Погода: что нового и как подключить

## 1. Приложение
Замени файлы в проекте на новые из `WeatherSources/` и добавь `Shared.swift`
(новый файл, нужен и приложению, и виджету). Минимальная iOS: 17.

## 2. Название «Погода»
Target приложения → General → Display Name → `Погода`.

## 3. Иконка
Перетащи `Assets/AppIcon.appiconset` в `Assets.xcassets` (замени старую).
В иконке три варианта: обычная, тёмная и tinted для iOS 18.
Target → Build Settings → Primary App Icon Set Name = `AppIcon`.

## 4. Виджет
1. File → New → Target → Widget Extension, имя `WeatherWidget`.
   Галки Live Activity, Control и Configuration App Intent сними.
2. Удали сгенерированные файлы расширения, добавь `WeatherWidget/WeatherWidget.swift`.
3. Для файлов `Models.swift`, `Theme.swift`, `Sky.swift`, `Shared.swift` отметь
   в Target Membership ещё и `WeatherWidget`.
4. Deployment target расширения: iOS 17.

Виджет показывает первый город в списке (порядок меняется в «Города» → Изменить)
и ту же тему, что в приложении. Размеры: малый, средний, большой и три
виджета для экрана блокировки.

## 5. App Group (чтобы виджет знал город и тему)
Signing & Capabilities → + Capability → App Groups, в обоих таргетах одна и та же группа.
Впиши её в `SharedStore.group` в `Shared.swift`.
Без группы виджет работает, но всегда показывает Екатеринбург и автотему.
