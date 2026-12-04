//
//  FullWorkflowView.swift
//  iOSSmartCoachSDKSample
//
//  Created by Wyeth Shamp on 1/28/26.
//

import SwiftUI
import SmartCoachSDK

struct FullWorkflowView: View {
    @State private var viewModel = FullWorkflowViewModel()
    @State private var lowMPH = Int(RadarSpeedRange.minimumMPH)
    @State private var highMPH = Int(RadarSpeedRange.maximumMPH)
    @State private var sensitivityLevel = Int(RadarSensitivity.default.level)
    
    var measurementFormatter: MeasurementFormatter {
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .providedUnit
        return formatter
    }
    @ViewBuilder
    func deviceInfoView(device: any SmartCoachRadar) -> some View {
        VStack {
            Text("Device ID: \(device.id)")
                .font(.headline)
            Text("RSSI: \(device.rssi)")
            Text("Device Type: \(device.deviceType.description)")
            Text("MAC Address: \(device.macAddress ?? "")")
            Text("Measurement Unit: \(device.measurementUnit.description)")
            Text("Battery Level: \(device.batteryLevel.description)")
            Text("Power Source: \(device.powerSource.description)")
            Text("Model Number: \(device.modelNumber ?? "unknown")")
        }
    }

    /// Radar settings. Each control shows the value from the session state where the SDK
    /// reports one (unit, privacy mode); the app owns the range and sensitivity values.
    @ViewBuilder
    func deviceSettingsView(device: any SmartCoachRadar) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Radar Settings").font(.headline)

            HStack {
                Text("Units")
                Spacer()
                Button("mph") { viewModel.setUnit(.mph) }
                    .buttonStyle(.bordered)
                    .disabled(device.measurementUnit == .mph)
                Button("kph") { viewModel.setUnit(.kph) }
                    .buttonStyle(.bordered)
                    .disabled(device.measurementUnit == .kph)
            }

            VStack(alignment: .leading, spacing: 4) {
                Stepper("Low: \(lowMPH) mph", value: $lowMPH,
                        in: Int(RadarSpeedRange.minimumMPH)...highMPH, step: 5)
                Stepper("High: \(highMPH) mph", value: $highMPH,
                        in: lowMPH...Int(RadarSpeedRange.maximumMPH), step: 5)
                Button("Apply Speed Range") { viewModel.setSpeedRange(lowMPH: lowMPH, highMPH: highMPH) }
                    .buttonStyle(.bordered)
            }

            // Sensitivity is a SmartCoach 1 setting.
            if device.deviceType == .smartCoach1 {
                VStack(alignment: .leading, spacing: 4) {
                    Stepper("Sensitivity: \(sensitivityLevel)/10", value: $sensitivityLevel,
                            in: Int(RadarSensitivity.minimumLevel)...Int(RadarSensitivity.maximumLevel))
                    Button("Apply Sensitivity") { viewModel.setSensitivity(level: sensitivityLevel) }
                        .buttonStyle(.bordered)
                }
            }

            // Privacy mode is a SmartCoach 2 setting. The toggle shows what the SDK last
            // applied (it comes back through the session state), never a saved value.
            if device.supportsPrivacyMode {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Privacy Mode", isOn: Binding(
                        get: { device.isPrivacyModeEnabled },
                        set: { viewModel.setPrivacyMode($0) }
                    ))
                    Text("Hides speeds on the radar's display. Off again after every connection.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }

            if let message = viewModel.settingsMessage {
                Text(message).font(.caption).foregroundColor(.secondary)
            }
        }
        .padding(.horizontal)
    }

    /// Direction and velocity type, plus tilt when the radar reports it (SmartCoach 2).
    private func readingDetail(_ reading: MeasurementData) -> String {
        var parts = [reading.direction.description, reading.velocityType.description]
        if let tilt = reading.tilt {
            parts.append("tilt \(tilt.description)")
        }
        return parts.joined(separator: " · ")
    }
    
    var body: some View {
        ScrollView {
        VStack {
            
            RadarStatusView(state: viewModel.sessionState)
            Spacer().frame(height: 50)
            connectionActionButton
            Spacer().frame(height: 50)
            switch viewModel.sessionState {
            case .scanning:
                deviceListView
            case let .connected(connectedDevice):
                VStack(spacing: 16) {
                    deviceInfoView(device: connectedDevice)
                    Divider()
                    deviceSettingsView(device: connectedDevice)
                    Divider()
                    Button("Start Measuring") {
                        viewModel.startMeasuring()
                    }.buttonStyle(.bordered)
                }
            case let .measuring(connectedDevice):
                
                VStack(spacing: 16) {
                    deviceInfoView(device: connectedDevice)
                    Divider()
                    deviceSettingsView(device: connectedDevice)
                    Divider()
                    Button("Stop Measuring") {
                        viewModel.stopMeasuring()
                    }.buttonStyle(.bordered)
                }
                if viewModel.speeds.isEmpty {
                    Text("Waiting for readings...")
                        .foregroundColor(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(viewModel.speeds.prefix(10).enumerated()), id: \.offset) { _, reading in
                            HStack {
                                Text(measurementFormatter.string(from: reading.measurement))
                                    .font(.system(.body, design: .monospaced))
                                Spacer()
                                Text(readingDetail(reading))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding()
                }
                
                
            default:
                EmptyView()
            }
            Spacer()
        }
        }.task {
            await viewModel.startMonitoring()
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK") { }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
    
    @ViewBuilder
    private var deviceListView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack {
                ForEach(viewModel.availableDevices, id: \.id) { device in
                    HStack {
                        
                        VStack(alignment: .leading) {
                            Text(device.id)
                                .font(.headline)
                            Text("\(device.deviceType.description) · RSSI: \(device.rssi)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        
                        Spacer()
                        // Signal strength indicator
                        SignalStrengthView(level: RadarConnectionStrength(rssi: device.rssi))
                            .frame(width: 24, height: 24)
                        Button("Connect") {
                            viewModel.connectToDevice(device)
                        }.buttonStyle(.bordered)
                        
                    }
                }
            }.padding()
        }
    }
    
    @ViewBuilder
    private var connectionActionButton: some View {
        switch viewModel.sessionState {
        case .disconnected:
            HStack {
                Button("Scan") {
                    viewModel.startScanning(autoConnect: false)
                }
                .buttonStyle(.borderedProminent)
                Button("Scan with Auto-Connect") {
                    viewModel.startScanning(autoConnect: true)
                }
                .buttonStyle(.borderedProminent)
            }
            
        case .connected, .connecting, .reconnecting, .measuring:
            Button("Disconnect") {
                viewModel.disconnect()
            }
            .buttonStyle(.bordered)
        case .scanning:
            Button("Stop Scanning") {
                viewModel.stopScanning()
            }
            .buttonStyle(.bordered)
        @unknown default:
            EmptyView()
        }
    }
}

#Preview {
    FullWorkflowView()
}
