import SwiftUI

/// All interactions in the tour are local previews, including file operations.
struct QuickStartView: View {
    var full = false
    var cameraAvailable = false
    var inNotch = false
    var finish: () -> Void
    @AppStorage(AppLanguage.preferenceKey) private var language = AppLanguage.english.rawValue
    @AppStorage(WindowPalette.key) private var palette = WindowPalette.graphite
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var index = 0
    @State var demo = false
    private var ru: Bool { language == "ru" }
    private func t(_ en: String, _ russian: String) -> String { ru ? russian : en }
    enum Page: String, CaseIterable {
        case panel, light, awake, shelf, notch, monitor, disk, battery, widgets, custom
        var icon: String {
            switch self {
            case .panel: "menubar.rectangle"
            case .light: "sun.max.fill"
            case .awake: "moon.stars.fill"
            case .shelf: "tray.full.fill"
            case .notch: "macbook"
            case .monitor: "waveform.path.ecg"
            case .disk: "internaldrive.fill"
            case .battery: "battery.75percent"
            case .widgets: "square.grid.2x2.fill"
            case .custom: "slider.horizontal.3"
            }
        }
    }
    static func pages(full: Bool, camera: Bool) -> [Page] {
        Page.allCases.filter { page in
            switch page {
            case .notch: return full && camera
            case .monitor, .disk, .battery, .widgets: return full
            default: return true
            }
        }
    }
    private var pages: [Page] { Self.pages(full: full, camera: cameraAvailable) }
    private var page: Page { pages[index] }
    private func title(_ p: Page) -> String {
        switch p {
        case .panel: t("Your controls", "Панель управления")
        case .light: t("Brightness", "Яркость")
        case .awake: t("Keep Awake", "Не спать")
        case .shelf: t("File Shelf", "Полка файлов")
        case .notch: t("Camera panel", "Чёлка")
        case .monitor: t("System Monitor", "Мониторинг")
        case .disk: t("Storage", "Хранилище")
        case .battery: t("Battery Usage", "Аккумулятор")
        case .widgets: t("Widgets", "Виджеты")
        case .custom: t("Preferences", "Настройки")
        }
    }
    private var detail: String {
        switch page {
        case .panel:
            if inNotch { return t("Move the pointer to the camera to open Purrlight. Use the gear to return to menu bar mode.", "Подведите курсор к камере. В открывшейся панели нажмите шестерёнку, чтобы вернуться к режиму строки меню.") }
            return t("Click the cat in the menu bar. Right-click for more actions. The gear opens settings and this tour.", "Нажмите кота в строке меню. Правая кнопка открывает дополнительные действия. Шестерёнка ведёт к настройкам и этой экскурсии.")
        case .light: return t("Set two brightness levels in Controls. Use Minimum or Maximum to switch. macOS may ask for permission.", "Задайте два уровня в разделе «Управление». Переключайтесь кнопками «Минимум» и «Максимум». macOS может запросить разрешение.")
        case .awake:
            return t("Pick a duration or ∞ and press Start. ", "Выберите время или ∞ и нажмите «Начать». ") + (full
              ? t("Turn off the display icon for a black screen after one idle minute. Move the mouse to return.", "Выключите значок монитора, чтобы через минуту экран стал чёрным. Движение мыши вернёт изображение.")
              : t("Enable Keep screen on in Settings if the display should stay lit.", "В настройках включите «Не выключать экран», если дисплей должен оставаться включённым."))
        case .shelf:
            return t("Drag files to the shelf, preview with Space and drag out to copy or move. ", "Перетащите файлы на полку. Пробел откроет просмотр. Выберите перенос или копирование и перетащите файлы в папку. ") + (full ? t("Select items for AirDrop or use Move To for undo.", "Выделенное можно отправить через AirDrop. Для отмены используйте перенос через «Перенести в…».") : t("Clearing the shelf keeps the originals.", "Очистка полки сохраняет оригиналы."))
        case .notch: return t("Choose the camera panel in Controls. Drag files to the camera to open the shelf. Lock it to reopen on hover.", "Включите режим чёлки в «Управлении». Потяните файл к камере, чтобы открылась полка. Замок открывает полку и при обычном наведении.")
        case .monitor: return t("Open the panel for live CPU load, memory and SSD usage. The percentages show the fraction in use.", "Откройте панель, чтобы увидеть загрузку процессора, занятую память и место на SSD. Полосы показывают занятую долю.")
        case .disk: return t("Select a drive and scan. Hover over a ring, click a folder or search by name. Check selected items before moving them to Trash.", "Выберите диск и запустите сканирование. Наведите курсор на сектор, откройте папку или используйте поиск. Перед переносом в Корзину проверьте выделение.")
        case .battery: return t("Hover over a time interval to see app activity on battery. The app ranking is an estimate. Turn off recording to stop sampling.", "Наведите курсор на интервал, чтобы увидеть активность приложений без зарядки. Рейтинг даёт оценку. Чтобы прекратить сбор, выключите запись.")
        case .widgets: return t("Right-click the desktop, edit widgets and search for Purrlight. Add a dashboard or a quick timer. macOS schedules updates.", "Нажмите правой кнопкой на рабочем столе, выберите изменение виджетов и найдите Purrlight. Добавьте панель или таймер. Частоту обновлений определяет macOS.")
        case .custom: return t("Assign shortcuts in Controls, set power rules in Automation and choose a theme in Appearance. Reopen the tour from Settings.", "В «Управлении» назначьте сочетания клавиш. В «Автоматизации» задайте правила питания. Во «Внешнем виде» выберите тему. Экскурсия всегда доступна в настройках.")
        }
    }
    private var previewResult: String {
        switch page {
        case .panel: t("Brightness  ·  Timer  ·  Shelf", "Яркость  ·  Таймер  ·  Полка")
        case .light: "25%  →  100%"
        case .awake: "14:59  ·  " + t("Awake", "Не спать")
        case .shelf: t("1 file on shelf", "На полке 1 файл")
        case .notch: t("Hover → Shelf", "Наведение → Полка")
        case .monitor: t("RAM  8 / 16 GB", "ОЗУ  8 / 16 ГБ")
        case .disk: t("Downloads → Video  ·  6 GB", "Загрузки → Видео  ·  6 ГБ")
        case .battery: t("Charge used  4%", "Потрачено  4%")
        case .widgets: t("Keep Awake  ·  30 min", "Не спать  ·  30 мин")
        case .custom: t("Lagoon selected", "Выбрана «Лагуна»")
        }
    }
    private var example: String {
        switch page {
        case .panel: t("Open controls", "Открыть панель")
        case .light: t("Maximum", "Максимум")
        case .awake: "15:00"
        case .shelf: demo ? "IMG_024.jpg  →  " + t("Shelf", "Полка") : "IMG_024.jpg"
        case .notch: t("Lock shelf", "Закрепить полку")
        case .monitor: t("CPU  24%", "ЦП  24%")
        case .disk: t("Downloads  ·  8 GB", "Загрузки  ·  8 ГБ")
        case .battery: "12:00 – 12:30    86% → 82%"
        case .widgets: t("Add widget", "Добавить виджет")
        case .custom: t("Lagoon", "Лагуна")
        }
    }
    private func select(_ i: Int) { guard pages.indices.contains(i) else { return }; demo = false; index = i }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Purrlight").font(.system(size: 20, weight: .bold, design: .rounded)).padding(.bottom, 12)
                ForEach(pages.indices, id: \.self) { i in
                    Button { select(i) } label: {
                        HStack {
                            Image(systemName: pages[i].icon).frame(width: 18)
                            Text(title(pages[i])).font(.callout.weight(.medium))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        .background(palette.accent.opacity(i == index ? 0.19 : 0), in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).accessibilityAddTraits(i == index ? .isSelected : [])
                }
                Spacer()
                Button(t("Skip tour", "Пропустить"), action: finish).buttonStyle(.plain).foregroundStyle(.secondary)
            }.padding(16).frame(width: 195).background(.black.opacity(0.20))
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(t("Quick tour", "Быстрая экскурсия")).font(.headline)
                    Spacer()
                    Text("\(index + 1) / \(pages.count)").monospacedDigit()
                }.foregroundStyle(palette.accent)
                ProgressView(value: Double(index + 1), total: Double(pages.count)).tint(palette.accent)
                VStack(spacing: 12) {
                    Image(systemName: demo && page == .shelf ? "tray.and.arrow.down.fill" : page.icon).font(.system(size: 34, weight: .medium))
                        .foregroundStyle(palette.accent).symbolRenderingMode(.hierarchical)
                    HStack {
                        if demo { Image(systemName: "checkmark.circle.fill") }
                        Text(demo ? previewResult : example).font(.headline.monospacedDigit())
                    }.padding(.horizontal, 15).padding(.vertical, 8)
                     .background(palette.accent.opacity(demo ? 0.28 : 0.09), in: Capsule())
                     .overlay(Capsule().strokeBorder(palette.accent.opacity(demo ? 1 : 0.2), lineWidth: 1.5))
                    Button(demo ? t("Reset example", "Сначала") : t("Show example", "Показать пример")) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { demo.toggle() }
                    }.buttonStyle(.plain).foregroundStyle(palette.accent)
                }.frame(maxWidth: .infinity, minHeight: 152).background(demo && page == .custom ? Color.teal.opacity(0.35) : Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 18))
                Text(title(page)).font(.system(size: 23, weight: .bold, design: .rounded))
                Text(detail).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack {
                    Button(t("Back", "Назад")) { select(index - 1) }.disabled(index == 0)
                    Spacer()
                    Button(index + 1 == pages.count ? t("Done", "Готово") : t("Next", "Далее")) {
                        if index + 1 == pages.count { finish() } else { select(index + 1) }
                    }.keyboardShortcut(.defaultAction)
                }.controlSize(.large)
            }.padding(24)
        }.frame(width: 645, height: 490).background(palette.background).preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, (AppLanguage(rawValue: language) ?? .english).locale)
    }
}
