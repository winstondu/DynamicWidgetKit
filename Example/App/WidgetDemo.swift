import AppIntents
import CoreLocation
import DynamicWidgetKit
import SwiftUI

struct DemoIntentPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [DynamicWidgetIntents.self] }
}

final class Delegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == Demo.sessionID, let transfers = Demo.transfers else {
            completionHandler()
            return
        }
        transfers.resumeEvents(completion: completionHandler)
    }
}

extension Color {
    static let ink = Color(red: 0.16, green: 0.14, blue: 0.38)
    static let iris = Color(red: 0.39, green: 0.34, blue: 0.91)
    static let lime = Color(red: 0.84, green: 0.98, blue: 0.46)
}

@main
struct WidgetDemo: App {
    @UIApplicationDelegateAdaptor(Delegate.self) var delegate
    @AppStorage("finishedSetup") private var finishedSetup = false

    init() { WidgetHost.register(Demo.host) }

    var body: some Scene {
        WindowGroup {
            Group {
                if finishedSetup {
                    Library()
                } else {
                    Permissions { finishedSetup = true }
                }
            }.tint(.iris)
        }
    }
}

private final class Access: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var status: CLAuthorizationStatus = .notDetermined
    var enabled: Bool { status == .authorizedAlways || status == .authorizedWhenInUse }

    override init() {
        super.init()
        status = manager.authorizationStatus
        manager.delegate = self
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
    }

    func request() {
        if status == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

struct Permissions: View {
    @StateObject private var access = Access()
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 10) {
                        Image("Mark").resizable().frame(width: 44, height: 44)
                        Text("DynamicWidgetKit").font(.headline.bold())
                    }
                    .padding(.top, 28)
                    HStack(spacing: -12) {
                        ForEach(["travel", "subway", "counter"], id: \.self) { name in
                            Image(name).resizable().frame(width: 82, height: 82)
                                .rotationEffect(.degrees(name == "travel" ? -12 : name == "counter" ? 12 : 0))
                                .shadow(color: .black.opacity(0.16), radius: 8, y: 5)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 38)
                    .background(LinearGradient(colors: [.ink, .iris], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 32))
                    Text("Permissions").font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Button(action: access.request) {
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: "location.fill").foregroundStyle(Color.iris)
                                .frame(width: 38, height: 38).background(Color.iris.opacity(0.11), in: Circle())
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Location").font(.headline)
                                Text("NYC subway finds the nearest station on this device. Only its station ID goes to the arrivals service.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Text(access.enabled ? "Allowed" : access.status == .notDetermined ? "Allow location" : "Open Settings")
                                    .font(.subheadline.bold()).foregroundStyle(Color.iris)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: access.enabled ? "checkmark.circle.fill" : "circle")
                                .font(.title2).foregroundStyle(access.enabled ? Color.green : Color.secondary)
                        }.padding(18).background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 23))
                    }.buttonStyle(.plain)
                    Text("Travel checklist and Counter work without permissions.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(.horizontal, 22)
            }
            Button(action: done) {
                HStack {
                    Text(access.enabled ? "Continue" : "Continue without location")
                    Spacer()
                    Image(systemName: "arrow.right")
                }.font(.headline).padding(19).foregroundStyle(Color.ink).background(Color.lime, in: Capsule())
            }.padding(22)
        }.background(Color(.systemGroupedBackground))
    }
}
