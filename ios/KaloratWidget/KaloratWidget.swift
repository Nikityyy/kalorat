import SwiftUI
import WidgetKit

/// The streak as of a moment. The app saves how long it is and its last day
/// (see widget_service.dart); a day that passed without the app being opened
/// is noticed here.
struct Streak: TimelineEntry {
  let date: Date
  let days: Int
  let loggedToday: Bool
  let words: Words

  static let preview = Streak(date: Date(), days: 12, loggedToday: true, words: Words(language: nil))

  init(date: Date, days: Int, loggedToday: Bool, words: Words) {
    self.date = date
    self.days = days
    self.loggedToday = loggedToday
    self.words = words
  }

  init(at date: Date, from data: UserDefaults?) {
    let calendar = Calendar(identifier: .gregorian)
    let dayStart = data?.integer(forKey: "day_start_hour") ?? 0
    let today = calendar.startOfDay(for: date.addingTimeInterval(TimeInterval(-dayStart * 3600)))
    let last = Streak.day(data?.string(forKey: "last_day"), in: calendar)
    let since = last.flatMap { calendar.dateComponents([.day], from: $0, to: today).day }

    self.date = date
    loggedToday = since == 0
    days = since == 0 || since == 1 ? data?.integer(forKey: "streak_count") ?? 0 : 0
    words = Words(language: data?.string(forKey: "language"))
  }

  /// The day written as yyyy-MM-dd.
  private static func day(_ text: String?, in calendar: Calendar) -> Date? {
    let parts = (text ?? "").split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }

  /// When the next day of the app starts, and with it another streak.
  static func nextDay(after date: Date, from data: UserDefaults?) -> Date {
    let dayStart = data?.integer(forKey: "day_start_hour") ?? 0
    return Calendar.current.nextDate(
      after: date, matching: DateComponents(hour: dayStart, minute: 0),
      matchingPolicy: .nextTime) ?? date.addingTimeInterval(24 * 3600)
  }
}

/// The texts in the app's language, which may differ from the phone's.
struct Words {
  private let german: Bool

  init(language: String?) {
    german = (language ?? Locale.preferredLanguages.first ?? "en").hasPrefix("de")
  }

  func daysInARow(_ days: Int) -> String {
    if german { return days == 1 ? "Tag in Folge" : "Tage in Folge" }
    return days == 1 ? "day in a row" : "days in a row"
  }

  func title(_ streak: Streak) -> String {
    if streak.loggedToday { return german ? "Heute eingetragen" : "Logged today" }
    if streak.days > 0 { return german ? "Noch nichts eingetragen" : "Nothing logged yet" }
    return german ? "Starte eine Serie" : "Start a streak"
  }

  func text(_ streak: Streak) -> String {
    if streak.loggedToday { return german ? "Deine Serie ist sicher." : "Your streak is safe." }
    if streak.days > 0 {
      return german
        ? "Trag eine Mahlzeit ein, damit deine Serie bleibt." : "Log a meal to keep your streak."
    }
    return german ? "Trag heute deine erste Mahlzeit ein." : "Log your first meal today."
  }

  var description: String {
    german
      ? "Wie viele Tage in Folge du deine Mahlzeiten eingetragen hast"
      : "How many days in a row you have logged your meals"
  }
}

struct StreakProvider: TimelineProvider {
  private var data: UserDefaults? { UserDefaults(suiteName: AppGroup.identifier) }

  func placeholder(in context: Context) -> Streak { .preview }

  func getSnapshot(in context: Context, completion: @escaping (Streak) -> Void) {
    completion(context.isPreview ? .preview : Streak(at: Date(), from: data))
  }

  /// Now and the next two changes of day; the app asks for a new timeline
  /// whenever the streak changes.
  func getTimeline(in context: Context, completion: @escaping (Timeline<Streak>) -> Void) {
    let now = Date()
    let tomorrow = Streak.nextDay(after: now, from: data)
    let dayAfter = Streak.nextDay(after: tomorrow, from: data)
    let entries = [now, tomorrow, dayAfter].map { Streak(at: $0, from: data) }
    completion(Timeline(entries: entries, policy: .atEnd))
  }
}

struct StreakView: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.colorScheme) private var colorScheme
  let streak: Streak

  private var accent: Color {
    guard streak.loggedToday else { return Color(red: 0.93, green: 0.16, blue: 0.22) }
    return colorScheme == .dark
      ? Color(red: 0.12, green: 0.69, blue: 0.44) : Color(red: 0.06, green: 0.35, blue: 0.22)
  }

  private var flame: some View {
    Image(systemName: streak.loggedToday ? "flame.fill" : "flame")
  }

  var body: some View {
    content
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(
        "\(streak.days) \(streak.words.daysInARow(streak.days)). \(streak.words.title(streak))")
  }

  @ViewBuilder private var content: some View {
    if #available(iOS 16.0, *), family == .accessoryCircular {
      ZStack {
        AccessoryWidgetBackground()
        VStack(spacing: 0) {
          flame.font(.system(size: 16, weight: .semibold))
          Text("\(streak.days)").font(.system(size: 18, weight: .bold)).minimumScaleFactor(0.6)
        }
      }
      .onWidgetBackground(padding: 0)
    } else if #available(iOS 16.0, *), family == .accessoryInline {
      Label(
        "\(streak.days) \(streak.words.daysInARow(streak.days))",
        systemImage: streak.loggedToday ? "flame.fill" : "flame")
    } else if family == .systemMedium {
      HStack(spacing: 20) {
        count
        VStack(alignment: .leading, spacing: 4) {
          Text(streak.words.title(streak)).font(.headline)
          Text(streak.words.text(streak)).font(.subheadline).foregroundColor(.secondary)
        }
        Spacer(minLength: 0)
      }
      .onWidgetBackground(padding: 16)
    } else {
      HStack {
        VStack(alignment: .leading, spacing: 8) {
          count
          Text(streak.words.title(streak))
            .font(.caption.weight(.medium))
            .foregroundColor(streak.loggedToday ? .secondary : accent)
            .lineLimit(2)
        }
        Spacer(minLength: 0)
      }
      .onWidgetBackground(padding: 16)
    }
  }

  private var count: some View {
    VStack(alignment: .leading, spacing: 0) {
      flame.font(.system(size: 26, weight: .semibold)).foregroundColor(accent)
      Text("\(streak.days)")
        .font(.system(size: 40, weight: .bold))
        .minimumScaleFactor(0.5)
        .lineLimit(1)
      Text(streak.words.daysInARow(streak.days)).font(.caption).foregroundColor(.secondary)
    }
  }
}

extension View {
  /// From iOS 17 on the system draws the background and keeps the margins.
  @ViewBuilder fileprivate func onWidgetBackground(padding: CGFloat) -> some View {
    if #available(iOS 17.0, *) {
      containerBackground(for: .widget) { Color(.systemBackground) }
    } else {
      self.padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(padding > 0 ? Color(.systemBackground) : .clear)
    }
  }
}

@main
struct KaloratWidget: Widget {
  private var families: [WidgetFamily] {
    if #available(iOS 16.0, *) {
      return [.systemSmall, .systemMedium, .accessoryCircular, .accessoryInline]
    }
    return [.systemSmall, .systemMedium]
  }

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "KaloratWidget", provider: StreakProvider()) {
      StreakView(streak: $0)
    }
    .configurationDisplayName("Kalorat")
    .description(Words(language: nil).description)
    .supportedFamilies(families)
  }
}
