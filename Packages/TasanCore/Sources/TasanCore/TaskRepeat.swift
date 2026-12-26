import Foundation

/*
 * A repeating task ("Vie roskat joka sunnuntai") is one task at a
 * time: completing or skipping it makes the next copy, for the first
 * repeat day after both its own day and today, so a late one does
 * not pile up copies for days already gone. The copy keeps the
 * preparation lead and reminder time, and its id is derived from the
 * task and the day, so two phones completing it make one copy.
 */
public extension FamilyTask {
  var repeats: Bool { (repeatRule ?? .once) != .once }
}

public enum TaskRepeat {
  /// The day the next copy is for, or nil when the task does not repeat.
  public static func nextDay(after task: FamilyTask, today: Day, calendar: Calendar = .finnish) -> Day? {
    guard task.repeats, let rule = task.repeatRule else { return nil }
    let base = max(task.eventDay ?? task.prepDay ?? today, today)
    let weekdays = Set(task.repeatWeekdays ?? [])
    for offset in 1...7 {
      let day = base.adding(days: offset, calendar: calendar)
      switch rule {
      case .once: return nil
      case .daily: return day
      case .weekly: if weekdays.contains(day.isoWeekday(calendar: calendar)) { return day }
      }
    }
    return nil
  }

  /// The next open copy of a repeating task, or nil.
  public static func nextCopy(of task: FamilyTask, today: Day, now: Date, calendar: Calendar = .finnish) -> FamilyTask? {
    guard task.parentTaskID == nil, let next = nextDay(after: task, today: today, calendar: calendar) else { return nil }
    var copy = task
    copy.id = UUID(deterministic: "repeat|\(task.id)|\(next)")
    copy.status = .open
    copy.completedAt = nil
    copy.completedByID = nil
    copy.temporaryReturn = nil
    copy.nudgedAt = nil
    copy.occurrenceKey = nil
    copy.externalKey = nil
    copy.repeatNextID = nil
    copy.createdAt = now
    copy.steps = task.steps?.map { step in
      var step = step
      step.isDone = false
      step.doneAt = nil
      step.doneByID = nil
      return step
    }
    if let anchor = task.eventDay ?? task.prepDay {
      let shift = anchor.days(until: next, calendar: calendar)
      copy.eventDay = task.eventDay?.adding(days: shift, calendar: calendar)
      copy.prepDay = task.prepDay?.adding(days: shift, calendar: calendar)
      copy.reminder = task.reminder.flatMap { calendar.date(byAdding: .day, value: shift, to: $0) }
    } else {
      // A task without a day gets one, so the copy waits for its turn.
      copy.prepDay = next
      copy.reminder = nil
    }
    return copy
  }
}

extension FamilyState {
  mutating func makeNextRepeat(of task: inout FamilyTask, now: Date, calendar: Calendar = .finnish) {
    guard task.repeatNextID == nil,
      let copy = TaskRepeat.nextCopy(of: task, today: Day(date: now, calendar: calendar), now: now, calendar: calendar)
    else { return }
    task.repeatNextID = copy.id
    if self.task(copy.id) == nil { save(copy, now: now) }
  }

  /// Reopening a repeating task takes back the copy it made, if nobody has touched it yet.
  mutating func takeBackNextRepeat(of task: inout FamilyTask) {
    guard let nextID = task.repeatNextID else { return }
    task.repeatNextID = nil
    if let next = self.task(nextID), next.status == .open, next.modifiedAt == next.createdAt {
      delete(FamilyTask.self, id: nextID)
    }
  }
}
