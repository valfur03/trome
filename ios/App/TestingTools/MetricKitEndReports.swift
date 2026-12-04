#if WAKE_LOG
import MetricKit
import TROMECore

/// The reports of MetricKit on the ends of the app, written in the Wake log (`IOSEndReport`): a crash (a watchdog
/// included) and an end past the memory limit of the app, as iOS delivers them; and the counts of the ends of a day,
/// once a day, where alone an end for the memory of the phone shows.
/// A walk build only, on iOS 27, where MetricKit has this API; the app decides nothing on them.
@available(iOS 27.0, *)
enum MetricKitEndReports {
    static func listen(wakeLog: WakeLog) {
        let manager = MetricManager()
        Task { @MainActor in
            for await report in manager.diagnosticReports {
                if let end = endReport(report) {
                    wakeLog.recordIOSReport(end)
                }
            }
        }
        Task { @MainActor in
            for await report in manager.metricReports {
                wakeLog.recordIOSReport(dayReport(report))
            }
        }
    }

    private static func endReport(_ report: DiagnosticReport) -> IOSEndReport? {
        let build = report.environment.applicationBuildVersion
        switch report.result {
        case .crash(let crash):
            return .crash(crash.terminationCategory.flatMap(reason), during: report.timeRange, build: build)
        case .memoryException:
            return .memoryLimit(during: report.timeRange, build: build)
        default:
            // A hang, a slow launch, a use of the CPU or the disk: none of them ends the app.
            return nil
        }
    }

    private static func reason(_ category: CrashDiagnostic.TerminationCategory) -> IOSEndReport.EndReason? {
        switch category {
        case .badAccess: .badAccess
        case .abnormal: .abnormal
        case .illegalInstruction: .illegalInstruction
        case .watchdog: .watchdog
        case .taskTimeout: .taskTimeout
        case .fileLock: .fileLock
        default: nil
        }
    }

    private static func dayReport(_ report: MetricReport) -> IOSEndReport {
        var background: [IOSEndReport.EndReason: Int] = [:]
        var onScreen: [IOSEndReport.EndReason: Int] = [:]
        for value in report.intervalEntries.fullDayEntry.values {
            switch value {
            case .backgroundTermination(let ends):
                background = [
                    .normal: ends.normalTerminationCount,
                    .memoryLimit: ends.memoryLimitTerminationCount,
                    .highCPU: ends.highCPUTerminationCount,
                    .memoryPressure: ends.systemPressureTerminationCount,
                    .badAccess: ends.badAccessTerminationCount,
                    .abnormal: ends.abnormalTerminationCount,
                    .illegalInstruction: ends.illegalInstructionTerminationCount,
                    .watchdog: ends.watchdogTerminationCount,
                    .fileLock: ends.fileLockTerminationCount,
                    .taskTimeout: ends.taskTimeoutTerminationCount,
                ]
            case .foregroundTermination(let ends):
                onScreen = [
                    .normal: ends.normalTerminationCount,
                    .memoryLimit: ends.memoryLimitTerminationCount,
                    .badAccess: ends.badAccessTerminationCount,
                    .abnormal: ends.abnormalTerminationCount,
                    .illegalInstruction: ends.illegalInstructionTerminationCount,
                    .watchdog: ends.watchdogTerminationCount,
                ]
            default:
                break
            }
        }
        return .day(report.timeRange, background: background, onScreen: onScreen)
    }
}
#endif
