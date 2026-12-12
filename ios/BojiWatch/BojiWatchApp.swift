import SwiftUI
import HealthKit
import WatchKit

@main struct BojiWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) var delegate
    var body: some Scene { WindowGroup { WatchWorkoutView() } }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in await WatchWorkoutManager.shared.start(configuration: workoutConfiguration) }
    }
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in await WatchWorkoutManager.shared.recover() }
    }
}

private enum Iron {
    static let iron = Color(red: 13/255, green: 14/255, blue: 12/255)
    static let chalk = Color(red: 241/255, green: 240/255, blue: 234/255)
    static let ash = Color(red: 155/255, green: 158/255, blue: 150/255)
    static let signal = Color(red: 210/255, green: 245/255, blue: 60/255)
}

struct WatchWorkoutView: View {
    @State private var manager = WatchWorkoutManager.shared
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let started = manager.startedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let rate = WatchWorkoutWire.freshHeartRate(manager.heartRate, at: manager.heartRateAt, now: timeline.date)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Image(systemName: "heart.fill").font(.title3).foregroundStyle(rate == nil ? Iron.ash : Iron.signal)
                            Text(rate.map(String.init) ?? "—").font(.system(size: 60, weight: .bold).width(.compressed).monospacedDigit())
                                .foregroundStyle(rate == nil ? Iron.ash : Iron.chalk)
                        }.accessibilityLabel(rate.map { "心率 \($0) 次每分钟" } ?? "暂无心率")
                    }
                    if let ended = manager.endedAt {
                        Text(Duration.seconds(max(0, ended.timeIntervalSince(started))).formatted(.time(pattern: .hourMinuteSecond)))
                            .monospacedDigit()
                    } else { Text(started, style: .timer).monospacedDigit() }
                    Text(manager.context?.exercise ?? "力量训练").font(.headline).lineLimit(2)
                    if let number = manager.context?.setNumber { Text("第 \(number) 组").foregroundStyle(Iron.ash) }
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        if let end = manager.context?.restEndsAt, end > timeline.date {
                            HStack {
                                Text("休息")
                                Text(timerInterval: timeline.date...end, countsDown: true).monospacedDigit()
                            }.foregroundStyle(Iron.signal)
                        }
                    }
                    if manager.endedAt == nil {
                        Text(manager.heartRateAt == nil ? "正在采集，等待心率" : "心率更新 " + manager.heartRateAt!.formatted(date: .omitted, time: .standard))
                            .font(.caption2).foregroundStyle(Iron.ash)
                        Button("重试连接") { Task { await manager.retryConnection() } }.tint(Iron.signal)
                        Button("结束", role: .destructive) { manager.stop() }.tint(Iron.signal).foregroundStyle(Iron.iron)
                            .disabled(manager.finishing)
                    }
                } else {
                    Image(systemName: "heart.fill").font(.largeTitle).foregroundStyle(Iron.signal)
                    Text("波吉训练").font(.headline)
                    Text("在 iPhone 点「开始训练」，这里会显示心率、动作和休息。").font(.footnote).foregroundStyle(Iron.ash)
                    if manager.pendingContext?.finishRequested == false {
                        Button("连接当前训练") { Task { await manager.retryConnection() } }.tint(Iron.signal)
                    }
                    Button("授权 Apple 健康") { Task { _ = await manager.authorize() } }.tint(Iron.signal)
                }
                if let status = manager.status { Text(status).font(.footnote).foregroundStyle(Iron.ash) }
            }.frame(maxWidth: .infinity).padding(.horizontal, 6)
        }.background(Iron.iron).foregroundStyle(Iron.chalk)
    }
}
