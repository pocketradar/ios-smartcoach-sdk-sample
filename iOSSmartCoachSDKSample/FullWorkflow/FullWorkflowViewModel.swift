//
//  FullWorkflowViewModel.swift
//  iOSSmartCoachSDKSample
//
//  Created by Wyeth Shamp on 1/28/26.
//

import Foundation
import SmartCoachSDK

@MainActor
@Observable
class FullWorkflowViewModel {
    var sessionState: SmartCoachSessionState = SmartCoach.currentSessionState()
    var errorMessage: String?
    var availableDevices: [any SmartCoachRadar] = []
    /// Readings, newest first. Each carries the speed plus direction, velocity type and —
    /// on SmartCoach 2 — the radar's tilt.
    var speeds: [MeasurementData] = []
    /// Progress and result of the last radar setting change.
    var settingsMessage: String?
    private var speedsTask: Task<Void, Never>?

    /// Observes SDK session state for the lifetime of the calling task.
    ///
    /// Drive this from the view's `.task` modifier — SwiftUI cancels the task
    /// automatically when the view disappears, so there is no stored task to manage
    /// and no manual teardown to forget.
    func startMonitoring() async {
        do {
            for await state in try await SmartCoach.sessionStateStream() {
                sessionState = state
                switch state {
                case let .scanning(devices):
                    availableDevices = devices
                    cancelSpeedsTask()
                case .measuring:
                    availableDevices.removeAll()
                    // Measuring can also be started on the radar itself; the session
                    // follows it, so subscribe to the readings if we haven't already.
                    if speedsTask == nil {
                        startMeasuring()
                    }
                case let .disconnected(error):
                    availableDevices.removeAll()
                    cancelSpeedsTask()
                    settingsMessage = nil
                    // Surface the error but keep observing — exiting the loop here
                    // would leave the UI blind to every later state change.
                    if let error {
                        errorMessage = error.localizedDescription
                    }
                default:
                    availableDevices.removeAll()
                    cancelSpeedsTask()
                }
            }
        } catch SmartCoachError.notConfigured {
            errorMessage = "Please configure the SDK"
        } catch {
            errorMessage = "An unexpected error occurred: \(error.localizedDescription)"
        }
    }

    func connectToDevice(_ device: any SmartCoachRadar) {
        guard sessionState.rootState != .connected else { return }
        Task {
            do {
                try await SmartCoach.connect(to: device)
            } catch {
                errorMessage = "Connection failed: \(error.localizedDescription)"
            }
        }
    }

    func disconnect() {
        Task {
            await SmartCoach.disconnect()
        }
    }

    func startScanning(autoConnect: Bool) {
        guard sessionState.rootState != .scanning else { return }
        Task {
            do {
                try await SmartCoach.startScanning(connectToLastPairedDevice: autoConnect)
            } catch {
                errorMessage = "Failed to start scan: \(error.localizedDescription)"
            }
        }
    }

    func stopScanning() {
        Task {
            do {
                try await SmartCoach.stopScanning()
            } catch {
                errorMessage = "Failed to stop scan: \(error.localizedDescription)"
            }
        }
    }

    func startMeasuring() {
        // Valid from .connected, and from .measuring when the radar started on its own —
        // the SDK enforces this (SmartCoachError.invalidSessionState); the guard keeps
        // the UI honest and prevents a second subscription.
        guard speedsTask == nil,
              sessionState.rootState == .connected || sessionState.rootState == .measuring else { return }
        speeds.removeAll()
        speedsTask = Task { [weak self] in
            do {
                // The stream completes when measuring stops, the device disconnects,
                // or the connection is lost — the loop ends on its own.
                for await speed in try await SmartCoach.startMeasuring() {
                    self?.speeds.insert(speed, at: 0)
                }
            } catch {
                self?.errorMessage = "Failed to start measuring: \(error.localizedDescription)"
            }
        }
    }

    func stopMeasuring() {
        cancelSpeedsTask()
        guard sessionState.rootState == .measuring else { return }
        Task {
            do {
                try await SmartCoach.stopMeasuring()
            } catch {
                errorMessage = "Failed to stop measuring: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Radar settings

    func setUnit(_ unit: RadarMeasurementUnit) {
        runSetting("Units") { try await SmartCoach.setMeasurementUnit(unit) }
    }

    func setSpeedRange(lowMPH: Int, highMPH: Int) {
        // The failable initializer enforces the hardware limits (25 ≤ low ≤ high ≤ 130 mph).
        guard let range = RadarSpeedRange(lowMPH: UInt8(clamping: lowMPH), highMPH: UInt8(clamping: highMPH)) else {
            errorMessage = "Speed range must satisfy 25 ≤ low ≤ high ≤ 130 mph"
            return
        }
        runSetting("Speed range") { try await SmartCoach.setSpeedRange(range) }
    }

    /// SmartCoach 1 only — throws `featureNotSupported` on SmartCoach 2.
    func setSensitivity(level: Int) {
        guard let sensitivity = RadarSensitivity(level: UInt8(clamping: level)) else {
            errorMessage = "Sensitivity must be 1…10"
            return
        }
        runSetting("Sensitivity") { try await SmartCoach.setSensitivity(sensitivity) }
    }

    /// SmartCoach 2 only — throws `featureNotSupported` on SmartCoach 1. While on, the
    /// radar does not show speeds on its own display; readings still reach the app.
    /// The radar turns it off whenever the connection drops.
    func setPrivacyMode(_ enabled: Bool) {
        runSetting("Privacy mode") { try await SmartCoach.setPrivacyMode(enabled) }
    }

    /// Settings calls return once the radar has confirmed the change, so show a pending
    /// state while waiting. They are valid only while connected or measuring.
    private func runSetting(_ label: String, _ body: @escaping @MainActor () async throws -> Void) {
        settingsMessage = "\(label): waiting for the radar…"
        Task {
            do {
                try await body()
                settingsMessage = "\(label): applied"
            } catch SmartCoachError.commandFailed {
                settingsMessage = "\(label): the radar did not accept the change"
            } catch SmartCoachError.featureNotSupported {
                settingsMessage = "\(label): not supported on this radar"
            } catch {
                settingsMessage = "\(label): failed"
                errorMessage = error.localizedDescription
            }
        }
    }

    private func cancelSpeedsTask() {
        speedsTask?.cancel()
        speedsTask = nil
        speeds.removeAll()
    }

    // No deinit cleanup is needed (or possible — deinit is nonisolated and cannot touch
    // this @MainActor property): the speeds task captures self weakly, so it cannot keep
    // this view model alive, and the measurement stream completes on stopMeasuring,
    // disconnect, or connection loss, ending the task with it.
}

enum RadarConnectionStrength: Int {
    case none = 0
    case weak
    case low
    case medium
    case strong
}

extension RadarConnectionStrength {
    init(rssi: Int) {
        switch rssi {
        case ..<(-90):
            self = .none
        case -90..<(-70):
            self = .weak
        case -70..<(-60):
            self = .low
        case -60..<(-50):
            self = .medium
        default:
            self = .strong
        }
    }
}
