import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var telegram = TelegramService.shared
    @AppStorage("telegram.apiID") private var apiIDText = ""
    @State private var apiHash = ""
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var stage = 0

    private var authState: String { telegram.authorizationState }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(systemName: "paperplane.fill").font(.title).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading) {
                    Text("Connect Telegram").font(.title2.bold())
                    Text("Your account stays on this Mac.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain)
            }

            if !authState.hasPrefix("authorizationStateReady") {
                Group {
                    if stage == 0 {
                        Text("Telegram API credentials").font(.headline)
                        Text("Create an API app at my.telegram.org and enter its API ID and API hash.")
                            .font(.caption).foregroundStyle(.secondary)
                        TextField("API ID", text: $apiIDText)
                            .textFieldStyle(.roundedBorder)
                        SecureField("API Hash", text: $apiHash)
                            .textFieldStyle(.roundedBorder)
                        Button("Continue") { Task { await startConnection() } }
                            .buttonStyle(.borderedProminent).disabled(isWorking)
                    } else if authState == "authorizationStateWaitPhoneNumber" || stage == 1 {
                        Text("Your phone number").font(.headline)
                        TextField("+8801XXXXXXXXX", text: $phone).textFieldStyle(.roundedBorder)
                        Button("Send login code") { Task { await submitPhone() } }
                            .buttonStyle(.borderedProminent).disabled(isWorking || phone.isEmpty)
                    } else if authState == "authorizationStateWaitCode" || stage == 2 {
                        Text("Enter Telegram login code").font(.headline)
                        Text("Check the Telegram app on your other device.").font(.caption).foregroundStyle(.secondary)
                        TextField("Login code", text: $code).textFieldStyle(.roundedBorder)
                        Button("Verify code") { Task { await submitCode() } }
                            .buttonStyle(.borderedProminent).disabled(isWorking || code.isEmpty)
                    } else if authState == "authorizationStateWaitPassword" || stage == 3 {
                        Text("Two-Step Verification").font(.headline)
                        SecureField("Telegram cloud password", text: $password).textFieldStyle(.roundedBorder)
                        Button("Verify password") { Task { await submitPassword() } }
                            .buttonStyle(.borderedProminent).disabled(isWorking || password.isEmpty)
                    } else {
                        ProgressView()
                        Text("Waiting for Telegram…").foregroundStyle(.secondary)
                    }
                }
            } else {
                Label("Telegram connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("Done") { model.isConnected = true; model.accountName = "Telegram account"; dismiss() }
                    .buttonStyle(.borderedProminent)
            }

            if isWorking { ProgressView().controlSize(.small) }
            if let errorMessage { Text(errorMessage).font(.caption).foregroundStyle(.red) }
            Spacer()
            Text("TeleDrive uses Telegram's official TDLib client library. Your login code and password are entered directly into this app and are not sent to TeleDrive servers.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(26)
        .onAppear { apiHash = KeychainStore.read("telegram.apiHash") ?? "" }
        .onChange(of: authState) { _, value in
            switch value {
            case "authorizationStateWaitPhoneNumber": stage = 1
            case "authorizationStateWaitCode": stage = 2
            case "authorizationStateWaitPassword": stage = 3
            case "authorizationStateReady": stage = 4
            default: break
            }
        }
    }

    private func startConnection() async {
        guard let id = Int(apiIDText), !apiHash.isEmpty else { errorMessage = "Enter a valid API ID and API hash."; return }
        isWorking = true; defer { isWorking = false }
        do {
            KeychainStore.save(apiHash, key: "telegram.apiHash")
            try await TelegramService.shared.start(apiID: id, apiHash: apiHash)
            stage = 1
        } catch { errorMessage = error.localizedDescription }
    }

    private func submitPhone() async {
        isWorking = true; defer { isWorking = false }
        do { try await TelegramService.shared.submitPhoneNumber(phone) } catch { errorMessage = error.localizedDescription }
    }
    private func submitCode() async {
        isWorking = true; defer { isWorking = false }
        do { try await TelegramService.shared.submitCode(code) } catch { errorMessage = error.localizedDescription }
    }
    private func submitPassword() async {
        isWorking = true; defer { isWorking = false }
        do { try await TelegramService.shared.submitPassword(password) } catch { errorMessage = error.localizedDescription }
    }
}
