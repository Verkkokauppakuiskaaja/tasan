import SwiftUI
import TasanCore

/*
 * The family calendar inside the app: everyone's events in one
 * view. Tasks and their preparation days come from the family
 * data; each adult's own calendar events come from their phone
 * (this phone reads its own, the other adult's arrive as shared
 * busy blocks); subscribed calendars (club, school, work) are
 * fetched by each phone and shown in the child's colour.
 */
struct FamilyCalendarView: View {
  @Environment(AppModel.self) private var model
  @State private var hiddenMembers: Set<UUID> = []
  @State private var weekOffset = 0
  @State private var hiddenSubscriptions: Set<UUID> = []
  @State private var openedOccurrence: OpenedOccurrence?

  private struct OpenedOccurrence: Identifiable {
    var subscriptionID: UUID
    var occurrence: CalendarOccurrence
    var id: String { "\(subscriptionID)|\(occurrence.key)" }
  }

  var body: some View {
    let state = model.state
    // Opens from today; the arrows move one week at a time, earlier days stay reachable.
    let start = Day.today().adding(days: weekOffset * 7)
    let days = (0..<14).map { start.adding(days: $0) }

    NavigationStack {
      Screen {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
          HStack {
            TitleSection(title: String(localized: "Perheen kalenteri"), subtitle: String(localized: "Viikot \(start.isoWeek())–\(start.adding(days: 13).isoWeek())"))
          }
          HStack {
            Button { weekOffset -= 1 } label: { Image(systemName: "chevron.left") }
            Spacer()
            Button("Tänään") { weekOffset = 0 }.disabled(weekOffset == 0)
            Spacer()
            Button { weekOffset += 1 } label: { Image(systemName: "chevron.right") }
          }
          .font(AppTypography.headline)

          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AppSpacing.xs) {
              ForEach(state.adults) { member in
                Button {
                  if hiddenMembers.contains(member.id) { hiddenMembers.remove(member.id) } else { hiddenMembers.insert(member.id) }
                } label: {
                  HStack(spacing: 6) {
                    MemberAvatar(member: member, size: 22)
                    Text(member.name).font(AppTypography.caption.weight(.semibold))
                  }
                  .padding(.horizontal, AppSpacing.sm)
                  .padding(.vertical, 6)
                  .background(Capsule().fill(AppColor.card))
                  .opacity(hiddenMembers.contains(member.id) ? 0.4 : 1)
                }
                .buttonStyle(.plain)
              }
              ForEach(state.subscriptions.filter(\.enabled)) { subscription in
                Button {
                  if hiddenSubscriptions.contains(subscription.id) { hiddenSubscriptions.remove(subscription.id) } else { hiddenSubscriptions.insert(subscription.id) }
                } label: {
                  HStack(spacing: 6) {
                    Image(systemName: "calendar")
                      .foregroundColor(state.member(subscription.subjectMemberID).map { Color(hexString: $0.colorHex) } ?? AppColor.detail)
                    Text(subscription.name).font(AppTypography.caption.weight(.semibold))
                  }
                  .padding(.horizontal, AppSpacing.sm)
                  .padding(.vertical, 6)
                  .background(Capsule().fill(AppColor.card))
                  .opacity(hiddenSubscriptions.contains(subscription.id) ? 0.4 : 1)
                }
                .buttonStyle(.plain)
              }
            }
          }

          if !model.calendars.appleEnabled && !model.calendars.googleEnabled {
            Card {
              Text("Yhdistä oma kalenterisi asetuksista, niin näet omat menosi tässä ja tehtäväsi kalenterissasi.")
                .font(AppTypography.body)
                .foregroundColor(AppColor.textSecondary)
            }
          }

          ForEach(days, id: \.self) { day in
            let dayItems = CalendarDayEntry.entries(on: day, model: model, hiddenMembers: hiddenMembers, hiddenSubscriptions: hiddenSubscriptions)
            VStack(alignment: .leading, spacing: AppSpacing.xs) {
              HStack {
                Text(verbatim: "\(DateText.weekdayName(day.isoWeekday()).capitalized(with: .current)) \(DateText.dayMonth(day))")
                  .font(AppTypography.headline)
                  .foregroundColor(day == Day.today() ? AppColor.primaryForeground : AppColor.textPrimary)
                if day == Day.today() { Pill(text: String(localized: "Tänään")) }
              }
              if dayItems.isEmpty {
                Text(verbatim: "–").foregroundColor(AppColor.textSecondary)
              }
              ForEach(dayItems) { item in
                CalendarDayRow(item: item) { subscriptionID, occurrence in
                  openedOccurrence = OpenedOccurrence(subscriptionID: subscriptionID, occurrence: occurrence)
                }
              }
            }
            .padding(.vertical, AppSpacing.xxs)
            Divider()
          }
        }
      }
      .navigationDestination(for: UUID.self) { TaskDetailView(taskID: $0) }
      .refreshable {
        await model.refreshMyEvents()
        await model.refreshSubscriptions(force: true)
      }
      .task {
        await model.refreshMyEvents()
        await model.refreshSubscriptions()
      }
      .sheet(item: $openedOccurrence) { SubscribedEventSheet(subscriptionID: $0.subscriptionID, occurrence: $0.occurrence) }
    }
  }
}

/// One row of the family calendar: a task, a preparation day, an own or
/// the other adult's calendar event, or an event of a subscribed calendar.
/// Shared by the calendar tab and the Today view.
struct CalendarDayEntry: Identifiable {
  enum Kind { case event, prep, external, subscribed }
  var id: String
  var kind: Kind
  var title: String
  var time: String?
  var memberID: UUID?
  var taskID: UUID?
  var subscription: (id: UUID, name: String, occurrence: CalendarOccurrence)?
  /// Minutes after midnight for ordering; all-day items first.
  var order: Int = -1

  @MainActor
  static func entries(on day: Day, model: AppModel, hiddenMembers: Set<UUID> = [], hiddenSubscriptions: Set<UUID> = []) -> [CalendarDayEntry] {
    let state = model.state
    var result: [CalendarDayEntry] = []
    for task in state.tasks where task.status == .open {
      if let member = task.responsibleID, hiddenMembers.contains(member) { continue }
      if task.eventDay == day {
        let time = task.eventMinutes.map { DateText.time(minutes: $0) }
        result.append(CalendarDayEntry(id: "\(task.id)|e", kind: .event, title: state.displayTitle(of: task), time: time, memberID: task.responsibleID, taskID: task.id, order: task.eventMinutes ?? -1))
      }
      if let prep = task.prepDay, prep == day, prep != task.eventDay {
        result.append(CalendarDayEntry(id: "\(task.id)|p", kind: .prep, title: state.displayTitle(of: task), time: nil, memberID: task.responsibleID, taskID: task.id))
      }
    }

    let dayStart = day.date()
    let dayEnd = day.adding(days: 1).date()
    let minutes: (Date) -> Int = { date in
      let parts = Calendar.finnish.dateComponents([.hour, .minute], from: date)
      return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
    let formatter: (Date) -> String = { DateText.time($0) }

    if let meID = model.meID, !hiddenMembers.contains(meID) {
      for event in model.myEvents where event.start < dayEnd && event.end > dayStart {
        result.append(CalendarDayEntry(id: event.id, kind: .external, title: event.title, time: event.isAllDay ? nil : formatter(event.start), memberID: meID, taskID: nil, order: event.isAllDay ? -1 : minutes(event.start)))
      }
    }
    for subscription in state.subscriptions where subscription.enabled && !hiddenSubscriptions.contains(subscription.id) {
      for occurrence in model.subscribedEvents[subscription.id] ?? [] where occurrence.start < dayEnd && max(occurrence.end, occurrence.start.addingTimeInterval(1)) > dayStart {
        // A task made from this event is already on the list.
        if let task = state.task(externalKey: subscription.externalKey(for: occurrence)), task.status == .open, task.eventDay == day { continue }
        result.append(
          CalendarDayEntry(
            id: "\(subscription.id)|\(occurrence.key)",
            kind: .subscribed,
            title: occurrence.title,
            time: occurrence.isAllDay ? nil : "\(formatter(occurrence.start))–\(formatter(occurrence.end))",
            memberID: subscription.subjectMemberID,
            taskID: nil,
            subscription: (subscription.id, subscription.name, occurrence),
            order: occurrence.isAllDay ? -1 : minutes(occurrence.start)
          )
        )
      }
    }
    for busy in state.busy where busy.id != model.meID && !hiddenMembers.contains(busy.id) {
      for (index, block) in busy.blocks.enumerated() where block.start < dayEnd && block.end > dayStart {
        result.append(
          CalendarDayEntry(
            id: "\(busy.id)|\(index)",
            kind: .external,
            title: block.title ?? String(localized: "Varattu"),
            time: block.isAllDay ? nil : "\(formatter(block.start))–\(formatter(block.end))",
            memberID: busy.id,
            taskID: nil,
            order: block.isAllDay ? -1 : minutes(block.start)
          )
        )
      }
    }
    return result.sorted { $0.order < $1.order }
  }
}

struct CalendarDayRow: View {
  @Environment(AppModel.self) private var model
  let item: CalendarDayEntry
  var onOpenSubscribed: (UUID, CalendarOccurrence) -> Void

  var body: some View {
    let state = model.state
    let member = state.member(item.memberID)
    let color = member.map { Color(hexString: $0.colorHex) } ?? AppColor.success
    let row = HStack(spacing: AppSpacing.sm) {
      RoundedRectangle(cornerRadius: 2)
        .fill(color)
        .frame(width: 4, height: 34)
      VStack(alignment: .leading, spacing: 1) {
        Text(item.title)
          .font(item.kind == .external ? AppTypography.body : AppTypography.bodyMedium)
          .foregroundColor(item.kind == .external ? AppColor.textSecondary : AppColor.textPrimary)
        HStack(spacing: 6) {
          if let time = item.time { Text(time) }
          if let subscription = item.subscription {
            Text(verbatim: [member?.name, subscription.name].compactMap { $0 }.joined(separator: " · "))
          } else {
            Text(member?.name ?? String(localized: "Avoin"))
          }
          if item.kind == .prep { Text("· valmistelu") }
        }
        .font(AppTypography.caption)
        .foregroundColor(AppColor.textSecondary)
      }
      Spacer()
      if item.kind == .subscribed {
        Image(systemName: "calendar").foregroundColor(color)
      } else if item.kind != .external {
        Image(systemName: item.kind == .prep ? "hammer" : "checklist").foregroundColor(color)
      }
    }
    if let taskID = item.taskID {
      NavigationLink(value: taskID) { row }.buttonStyle(.plain)
    } else if let subscription = item.subscription {
      Button { onOpenSubscribed(subscription.id, subscription.occurrence) } label: { row }
        .buttonStyle(.plain)
    } else {
      row
    }
  }
}
