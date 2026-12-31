import DownloaderCore
import Foundation

/// A daily time window with its own speed limit. Times are minutes after midnight, local time.
struct SpeedSchedule: Codable, Equatable {
    var enabled = false
    var start = 8 * 60
    var end = 22 * 60
    var percent = 50

    init() {}

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        start = min(max(try values.decodeIfPresent(Int.self, forKey: .start) ?? start, 0), 1439)
        end = min(max(try values.decodeIfPresent(Int.self, forKey: .end) ?? end, 0), 1439)
        percent = min(max(try values.decodeIfPresent(Int.self, forKey: .percent) ?? percent, 10), 100)
    }

    /// Windows may cross midnight. Equal times cover the whole day.
    func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        return start < end ? (start..<end).contains(minute) : minute >= start || minute < end
    }

    static func date(minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
    }

    static func minutes(of date: Date) -> Int {
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    var endText: String { String(format: "%02d:%02d", end / 60, end % 60) }
}

extension UsenetSettings {
    static let speedSteps = Array(stride(from: 100, through: 10, by: -10))

    func activeSpeedPercent(at date: Date = .now) -> Int {
        speedSchedule.isActive(at: date) ? speedSchedule.percent : speedLimitPercent
    }

    func speedLimitBytesPerSecond(at date: Date) -> Double? {
        let percent = activeSpeedPercent(at: date)
        return lineSpeed > 0 && percent < 100 ? lineSpeed * 1_000_000 * Double(percent) / 100 : nil
    }

    var speedLimitBytesPerSecond: Double? { speedLimitBytesPerSecond(at: .now) }
}

extension DirectDownloadsModel {
    /// Changes the limit that applies right now: the one of the running schedule window or the general one.
    @discardableResult
    func setActiveSpeedPercent(_ percent: Int) -> Bool {
        guard settings.lineSpeed > 0, UsenetSettings.speedSteps.contains(percent) else { return false }
        return changeSettings {
            if $0.speedSchedule.isActive(at: .now) { $0.speedSchedule.percent = percent }
            else { $0.speedLimitPercent = percent }
        }
    }

    /// The end of the running schedule window, for display next to the limit.
    var speedScheduleEnd: String? {
        settings.speedSchedule.isActive(at: .now) ? settings.speedSchedule.endText : nil
    }

    func applySpeedLimit() {
        let limit = settings.speedLimitBytesPerSecond
        Task { await DownloadRateLimit.shared.set(bytesPerSecond: limit) }
        if !settings.speedSchedule.enabled {
            speedScheduleTask?.cancel()
            speedScheduleTask = nil
        } else if speedScheduleTask == nil {
            // Checks the clock so that sleep and time changes need no special handling.
            speedScheduleTask = Task { [weak self] in
                while true {
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    guard let self else { return }
                    let current = self.settings.speedLimitBytesPerSecond
                    await DownloadRateLimit.shared.set(bytesPerSecond: current)
                }
            }
        }
    }
}
