import BackgroundTasks
import Foundation

enum Maintenance {
    static let identifier = "com.hgsldswk.dustshine.daily"

    static func schedule() {
        let task = BGAppRefreshTaskRequest(identifier: identifier)
        task.earliestBeginDate = Calendar.current.dateInterval(of: .day, for: Date())?.end
        try? BGTaskScheduler.shared.submit(task)
    }

    static func run() async {
        schedule()
        try? Storage.snapshot()
        guard let data = try? Storage.load() else { return }
        await Reminders.schedule(data)
    }
}
