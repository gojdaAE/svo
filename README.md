# Погода: что нового и как подключить

## 1. Приложение
Замени файлы в проекте на новые из `WeatherSources/` и добавь `Shared.swift`
(новый файл, нужен и приложению, и виджету). Минимальная iOS: 17.

## 2. Название «Погода»
Target приложения → General → Display Name → `Погода`.

## 3. Иконка
Перетащи `Assets/Assets.xcassets/AppIcon.appiconset` в `Assets.xcassets` (замени старую).
В иконке три варианта: обычная, тёмная и tinted для iOS 18.
Target → Build Settings → Primary App Icon Set Name = `AppIcon`.

## 4. Виджет
1. File → New → Target → Widget Extension, имя `WeatherWidget`.
   Галки Live Activity, Control и Configuration App Intent сними.
2. Удали сгенерированные файлы расширения, добавь `WeatherWidget/WeatherWidget.swift`.
3. Для файлов `Models.swift`, `Theme.swift`, `Sky.swift`, `Shared.swift` отметь
   в Target Membership ещё и `WeatherWidget`.
4. Deployment target расширения: iOS 17.

Два виджета (долгое нажатие на экране «Домой» → «+» → «Погода»):
- **Погода** — малый, средний, большой, три для экрана блокировки. Город выбирается
  в настройках виджета (долгое нажатие → «Изменить виджет»); если не выбран, берётся
  первый в списке приложения. В почасовом ряду вставлены восход и закат, в большом —
  5 дней с полосками диапазона. Тема — как в приложении.
- **Показатель** — малый: ощущается, ветер, влажность, давление, УФ, осадки, солнце.

## 5. App Group (чтобы виджет знал город и тему)
Signing & Capabilities → + Capability → App Groups, в обоих таргетах одна и та же группа.
Идентификатор группы в `SharedStore.group` (`Shared.swift`) должен совпадать с `project.yml`: `group.com.example.weather.shared`.
Без группы виджет работает, но не видит города и тему приложения: показывает Екатеринбург и автотему.
