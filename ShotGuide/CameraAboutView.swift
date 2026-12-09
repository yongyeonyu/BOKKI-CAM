import SwiftUI

/// QAREL1114 (owner decision 11/14, audit D8): one About row at the bottom of the settings panel. It opens the
/// version, the support address, the privacy policy and the open-source notices. The policy text is the English
/// master copy in docs/app-support-privacy.md section 5; change both together.
struct CameraAboutRow: View {
    @State private var isPresented = CameraAboutRow.opensForScreenCheck

    /// `-ShotGuideUITestAboutSheet` with `-ShotGuideControlsExpanded` (acceptance builds only) shows the sheet for a screenshot.
    private static var opensForScreenCheck: Bool {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        return ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestAboutSheet")
        #else
        return false
        #endif
    }

    var body: some View {
        Button { isPresented = true } label: {
            Label("About", systemImage: "info.circle")
                .font(CameraSettingsUIStyle.rowFont)
                .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                .cameraSettingsRowSurface()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About")
        .accessibilityIdentifier("shotguide.camera.about.open")
        .sheet(isPresented: $isPresented) { CameraAboutView() }
    }
}

struct CameraAboutView: View {
    @Environment(\.dismiss) private var dismiss

    static let supportAddress = "support@bokkiyaw.com"
    static let privacyEffectiveDate = "2026-12-09"

    /// The policy as headed paragraphs, from docs/app-support-privacy.md section 5.
    static let privacyPolicy: [(title: String, text: String)] = [
        (title: "", text: "This policy covers the BOKKI CAM app and its support website. Contact the BOKKI CAM team at support@bokkiyaw.com about privacy."),
        (title: "Capture and on-device processing", text: "Camera and microphone access enable capture. Photo-library access enables saving and browsing media. Capture and image processing take place on your device; the app does not automatically upload captures to a developer server. Apple Photos, iCloud and device backups may sync files according to your settings."),
        (title: "Optional permissions", text: "Location may power the capture HUD, speed, maps and capture geotags. Location Tagging is on by default and can be turned off in the app's settings. Shared geotagged files can reveal location. Motion sensors support orientation and horizon features. Manage permissions in iOS Settings; disabling a permission may limit the associated feature."),
        (title: "Maps and service providers", text: "Map features may request tiles from sources including OpenFreeMap. Tile requests can disclose the requested map area and ordinary connection information, including your IP address, to the provider. See the OpenFreeMap policy. Apple services are governed by Apple's privacy policy."),
        (title: "Diagnostics and usage", text: "The app stores diagnostic logs on your device (device model, OS and app versions, capture settings, performance, errors and event times); they rotate based on size. When an error occurs, error information (camera and session settings, error codes, the support code and the app's recent diagnostic events) is sent automatically to PostHog (USA) so the problem can be fixed. The app also sends anonymous usage records to PostHog: app launch, which screens are opened, the capture settings and outcome of a take (mode, codec, resolution, frame rate, length range), and how long saving takes. They are not linked to you or used for tracking. Videos, photos, file names, locations, filter names and personal information are not included."),
        (title: "Support and this website", text: "Email support uses your sender address, message and any files you choose to attach to handle your request. Support mail is received at our official address (support@bokkiyaw.com) and processed by the email service provider. This website has no added advertising trackers or analytics scripts. Hosting and email providers may process connection and security information such as IP addresses, timestamps and message delivery data."),
        (title: "Retention and your choices", text: "Local temporary files and logs are managed by the app and iOS. Deleting the app may leave saved files in Photos or Files; manage those files there. You may request access, correction or deletion of support messages and attachments by emailing us. We retain support correspondence while needed to resolve your request and related follow-up, and delete it when no longer needed unless retention is required by law."),
        (title: "Sharing and changes", text: "We do not sell personal information or use it for advertising profiling. Information is shared only through your chosen sharing actions, requested support, necessary service processing, or legal requirements. We update this page and its effective date when practices change. Contact: support@bokkiyaw.com.")
    ]

    static var openSourceNotices: String {
        guard let url = Bundle.main.url(forResource: "OpenSourceNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Version", value: "\(AppVersionInfo.current.version) (\(AppVersionInfo.current.build))")
                    if let mail = URL(string: "mailto:\(Self.supportAddress)") {
                        Link(destination: mail) { LabeledContent("Support", value: Self.supportAddress) }
                            .accessibilityIdentifier("shotguide.camera.about.support")
                    }
                }
                Section {
                    NavigationLink("Privacy Policy") { PrivacyPolicyPage() }
                        .accessibilityIdentifier("shotguide.camera.about.privacy")
                    NavigationLink("Open-Source Notices") { noticesPage }
                        .accessibilityIdentifier("shotguide.camera.about.notices")
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            // PHG1208A01: About opens from the settings panel.
            .onAppear { ProductUsage.screen(.about) }
            .onDisappear { ProductUsage.returned(to: .settings) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var noticesPage: some View {
        ScrollView {
            Text(Self.openSourceNotices)
                .font(.footnote.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .textSelection(.enabled)
        }
        .navigationTitle("Open-Source Notices")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The privacy policy page, shown from About.
struct PrivacyPolicyPage: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Effective \(CameraAboutView.privacyEffectiveDate)").font(.footnote).foregroundStyle(.secondary)
                ForEach(Array(CameraAboutView.privacyPolicy.enumerated()), id: \.offset) { _, part in
                    VStack(alignment: .leading, spacing: 4) {
                        if !part.title.isEmpty { Text(part.title).font(.headline) }
                        Text(part.text).font(.body)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
