import SwiftUI
import TeleDriveCore

struct LoginView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var apiIDText = ""
    @State private var apiHash = ""
    @State private var isEditingCredentials = false
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var isWorking = false
    @State private var showResetConfirmation = false

    private var authState: TelegramAuthState { model.authState }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            Divider()

            contentBody

            if isWorking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Communicating with Telegram…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let infoMessage {
                Label(infoMessage, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Text("TeleDrive connects directly to Telegram through TDLib. Your API Hash and database encryption key are stored in macOS Keychain and never leave this Mac.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .onAppear {
            apiIDText = model.telegram.savedAPIIDString()
            if case .unconfigured = authState {
                isEditingCredentials = true
            }
        }
        .onChange(of: authState) { _, newState in
            errorMessage = nil
            infoMessage = nil
            if case .waitPhoneNumber = newState {
                isEditingCredentials = false
                code = ""
                password = ""
            } else if case .waitCode = newState {
                isEditingCredentials = false
            } else if case .waitPassword = newState {
                isEditingCredentials = false
                code = ""
            } else if case .ready = newState {
                isEditingCredentials = false
                code = ""
                password = ""
            }
        }
        .confirmationDialog(
            "Reset Telegram account and local session?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Session & Keep API Credentials", role: .destructive) {
                Task { await performReset(clearAPICredentials: false) }
            }
            Button("Reset Everything (Clear API Credentials)", role: .destructive) {
                Task { await performReset(clearAPICredentials: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the local encrypted TDLib database and signs you out on this Mac. Files already stored in Telegram are not deleted.")
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: "paperplane.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(authState.isReady ? "Telegram Account" : "Connect Telegram")
                    .font(.title2.bold())
                Text(authState.statusDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if isEditingCredentials {
            credentialsStep
        } else {
            switch authState {
            case .unconfigured, .closed:
                credentialsStep

            case .initializing, .waitTdlibParameters, .loggingOut, .closing:
                VStack(alignment: .leading, spacing: 10) {
                    ProgressView()
                    Text(authState.statusDescription)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)

            case .waitPhoneNumber:
                phoneStep

            case .waitCode(let delivery):
                codeStep(delivery: delivery)

            case .waitPassword(let challenge):
                passwordStep(challenge: challenge)

            case .waitEmailAddress, .waitEmailCode:
                VStack(alignment: .leading, spacing: 10) {
                    Text("Email Verification Required").font(.headline)
                    Text("Telegram requires verifying your login email before continuing. Complete email setup in the official Telegram app, then retry.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Reset Local Session") { showResetConfirmation = true }
                        .buttonStyle(.bordered)
                }

            case .waitRegistration:
                VStack(alignment: .leading, spacing: 10) {
                    Text("Account Not Registered").font(.headline)
                    Text("This phone number does not have a Telegram account yet. Create your account in the official Telegram app first, then sign in here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Try Another Number") {
                        Task { await performReset(clearAPICredentials: false) }
                    }
                    .buttonStyle(.bordered)
                }

            case .ready(let profile):
                connectedStep(profile: profile)

            case .failed(let message):
                VStack(alignment: .leading, spacing: 12) {
                    Label("Connection Error", systemImage: "exclamationmark.octagon.fill")
                        .font(.headline)
                        .foregroundStyle(.red)
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Edit API Credentials") {
                            isEditingCredentials = true
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Reset Local Session") {
                            showResetConfirmation = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var credentialsStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Telegram API Credentials").font(.headline)
            Text("Create an application at my.telegram.org and enter your numeric API ID and API Hash.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Link("Open my.telegram.org", destination: URL(string: "https://my.telegram.org")!)
                .font(.caption)

            TextField("API ID (e.g. 12345678)", text: $apiIDText)
                .textFieldStyle(.roundedBorder)

            SecureField(
                model.telegram.hasSavedCredentials() ? "API Hash (leave empty or enter new)" : "API Hash",
                text: $apiHash
            )
            .textFieldStyle(.roundedBorder)

            HStack {
                Button("Continue") { Task { await startConnection() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || apiIDText.trimmingCharacters(in: .whitespaces).isEmpty || apiHash.trimmingCharacters(in: .whitespaces).isEmpty)

                if model.telegram.hasSavedCredentials() && authState != .unconfigured {
                    Button("Cancel") { isEditingCredentials = false }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private var phoneStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sign in with Phone Number").font(.headline)
            Text("Include your international country code (for example, +14155550100 or +8801XXXXXXXXX).")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("+14155550100", text: $phone)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await submitPhone() } }

            HStack {
                Button("Send Login Code") { Task { await submitPhone() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || phone.trimmingCharacters(in: .whitespaces).isEmpty)

                Button("Edit API Credentials") {
                    isEditingCredentials = true
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func codeStep(delivery: CodeDeliveryInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Enter Login Code").font(.headline)
            Text(delivery.deliveryDescription)
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField(
                delivery.codeLength.map { "\($0)-digit code" } ?? "Login code",
                text: $code
            )
            .textFieldStyle(.roundedBorder)
            .onSubmit { Task { await submitCode() } }

            HStack {
                Button("Verify Code") { Task { await submitCode() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || code.trimmingCharacters(in: .whitespaces).isEmpty)

                if delivery.canResend {
                    Button("Resend Code") { Task { await resendCode() } }
                        .buttonStyle(.bordered)
                        .disabled(isWorking)
                }

                Button("Change Number") {
                    Task { await performReset(clearAPICredentials: false) }
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func passwordStep(challenge: PasswordChallengeInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Two-Step Verification").font(.headline)
            Text("Your Telegram account is protected with a cloud password.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !challenge.hint.isEmpty {
                Text("Password hint: \(challenge.hint)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            SecureField("Telegram cloud password", text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await submitPassword() } }

            Button("Verify Password") { Task { await submitPassword() } }
                .buttonStyle(.borderedProminent)
                .disabled(isWorking || password.isEmpty)
        }
    }

    private func connectedStep(profile: TelegramUserProfile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName).font(.headline)
                    if let handle = profile.formattedHandle {
                        Text(handle).font(.caption).foregroundStyle(.secondary)
                    }
                    if !profile.phoneNumber.isEmpty {
                        Text("+\(profile.phoneNumber)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            GroupBox("Session Security") {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Connection", value: model.connectionState.label)
                    LabeledContent("Database Encryption", value: model.telegram.hasDatabaseEncryptionKey() ? "Active (Keychain)" : "Pending")
                    LabeledContent("API Credentials", value: "Stored in Keychain")
                }
                .font(.caption)
                .padding(4)
            }

            HStack {
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)

                Spacer()

                Button("Sign Out") { Task { await performLogout() } }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)

                Button("Reset Account", role: .destructive) {
                    showResetConfirmation = true
                }
                .buttonStyle(.bordered)
                .disabled(isWorking)
            }
        }
    }

    // MARK: - Actions

    private func startConnection() async {
        errorMessage = nil
        infoMessage = nil
        guard let id = Int(apiIDText.trimmingCharacters(in: .whitespacesAndNewlines)), id > 0 else {
            errorMessage = TeleDriveError.invalidAPICredentials.localizedDescription
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.telegram.start(apiID: id, apiHash: apiHash)
            isEditingCredentials = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func submitPhone() async {
        errorMessage = nil
        infoMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.telegram.submitPhoneNumber(phone)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func submitCode() async {
        errorMessage = nil
        infoMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.telegram.submitCode(code)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func resendCode() async {
        errorMessage = nil
        infoMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.telegram.resendCode()
            infoMessage = "A new login code has been requested."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func submitPassword() async {
        errorMessage = nil
        infoMessage = nil
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.telegram.submitPassword(password)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performLogout() async {
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }
        await model.logOut()
    }

    private func performReset(clearAPICredentials: Bool) async {
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }
        await model.resetAccount(clearAPICredentials: clearAPICredentials)
        if clearAPICredentials {
            apiIDText = ""
            apiHash = ""
            isEditingCredentials = true
        }
    }
}
