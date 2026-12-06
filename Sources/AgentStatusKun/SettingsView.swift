import SwiftUI
import AppKit
import KunAppKit
import AgentStatusKunCore

/// 設定ダイアログの編集状態。変更は即時反映する（Apply/OK は持たない）。
@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var settings: AgentStatusKunCore.Settings {
        didSet {
            guard settings != oldValue else { return }
            onChange(settings)
        }
    }
    private let onChange: (AgentStatusKunCore.Settings) -> Void

    init(settings: AgentStatusKunCore.Settings, onChange: @escaping (AgentStatusKunCore.Settings) -> Void) {
        self.settings = settings
        self.onChange = onChange
    }
}

/// 設定ダイアログ本体。タブで機能ごとの設定を切り替える。各変更は即座に反映・保存される。
/// 「一般」タブ（自動起動・バージョン）は左端に置き、機能追加時はタブを右へ足す。
struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var loginItem: LoginItemController

    @State private var loginItemError: String?

    var body: some View {
        TabView {
            GeneralSettingsTab(loginItem: loginItem, errorMessage: $loginItemError)
                .tabItem { Text(L.string("tab.general")) }

            LimitSettingsTab(settings: $viewModel.settings.limit)
                .tabItem { Text(L.string("tab.limit")) }
        }
        .padding()
        .frame(width: 480, height: 340)
        .alert(L.string("alert.error.title"), isPresented: Binding(
            get: { loginItemError != nil },
            set: { if !$0 { loginItemError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(loginItemError ?? "")
        }
    }
}

/// 「一般」タブ。ログイン時の自動起動とバージョン表示。
struct GeneralSettingsTab: View {
    @ObservedObject var loginItem: LoginItemController
    @SwiftUI.Binding var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Toggle(L.string("settings.launch_at_login"), isOn: Binding(
                get: { loginItem.isEnabled },
                set: { newValue in
                    if let message = loginItem.setEnabled(newValue) {
                        errorMessage = message
                    }
                }
            ))

            Text(L.format("settings.version", UpdateService.currentVersion))
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// 「リミット」タブ。取得元 URL・更新間隔・表示するサービス。
struct LimitSettingsTab: View {
    @SwiftUI.Binding var settings: LimitSettings
    /// URL は入力のたびに取り直さないよう、確定（Return / 適用）したときだけ反映する。
    @State private var urlDraft: String = ""

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField(L.string("settings.limit.api_url"), text: $urlDraft)
                        .onSubmit(commitURL)
                    Button(L.string("settings.limit.apply"), action: commitURL)
                        .disabled(urlDraft == settings.apiURL)
                }
                Button(L.string("settings.limit.reset_url")) {
                    urlDraft = LimitSettings.defaultAPIURL
                    commitURL()
                }
                .disabled(settings.apiURL == LimitSettings.defaultAPIURL)
            }

            Picker(L.string("settings.limit.interval"), selection: $settings.refreshInterval) {
                ForEach(intervalChoices, id: \.self) { seconds in
                    Text(intervalLabel(seconds)).tag(seconds)
                }
            }

            Section(L.string("settings.limit.services")) {
                ForEach(ServiceKind.allCases, id: \.self) { kind in
                    Toggle(isOn: Binding(
                        get: { !settings.hiddenServices.contains(kind) },
                        set: { shown in
                            if shown { settings.hiddenServices.remove(kind) } else { settings.hiddenServices.insert(kind) }
                        }
                    )) {
                        HStack(spacing: 6) {
                            Image(nsImage: LimitIconRenderer.dotImage(for: kind))
                            Text(kind.displayName)
                        }
                    }
                }
                Text(L.string("settings.limit.services_note"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { urlDraft = settings.apiURL }
    }

    private var intervalChoices: [Int] {
        var choices = LimitSettings.refreshIntervalChoices
        if !choices.contains(settings.refreshInterval) { choices.append(settings.refreshInterval) }
        return choices.sorted()
    }

    private func intervalLabel(_ seconds: Int) -> String {
        seconds < 60 ? L.format("settings.limit.seconds", seconds) : L.format("settings.limit.minutes", seconds / 60)
    }

    private func commitURL() {
        let trimmed = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        urlDraft = trimmed
        guard !trimmed.isEmpty, trimmed != settings.apiURL else { return }
        settings.apiURL = trimmed
    }
}
