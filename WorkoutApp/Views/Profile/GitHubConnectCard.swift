import SwiftUI
import WorkoutCore
import WorkoutFlow

/// GitHub Connect — programs and exercise packs pull from a repo the
/// athlete owns; the app validates, then activates by content hash. The
/// app never writes definition files: editing happens on GitHub, this
/// card is the lens. Sign-in is the GitHub App device flow (no secret,
/// no scopes — repo access comes from installing the app on the repo).
struct GitHubConnectCard: View {
    @Environment(SessionEngine.self) private var engine
    @Environment(GitHubAuth.self) private var auth
    private let athleteProfile = AthleteProfileStore.shared
    @AppStorage("githubConnect.owner") private var owner = ""
    @AppStorage("githubConnect.repo") private var repo = ""
    @AppStorage("githubConnect.branch") private var branch = "main"
    @AppStorage("githubConnect.path") private var path = "content"
    @State private var status: String?
    @State private var pendingFiles: [(name: String, data: Data)]?
    @State private var pendingVersion: ContentVersion?
    @State private var isChecking = false

    private var location: GitHubContentClient.Location {
        GitHubContentClient.Location(owner: owner, repo: repo, branch: branch, path: path)
    }

    var body: some View {
        Card(.tile) {
            SectionLabel(text: "GitHub · programs come from your repo")
            VStack(alignment: .leading, spacing: 10) {
                authSection
                if case .signedIn = auth.phase {
                    locationFields
                    checkSection
                }
                if let status {
                    Text(status)
                        .sessionFont(11)
                        .foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var authSection: some View {
        switch auth.phase {
        case .signedOut:
            Button("Sign in with GitHub") { auth.signIn() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.matched)
        case .waitingForUser(let userCode, let verificationURL):
            VStack(alignment: .leading, spacing: 6) {
                Text("Enter this code on GitHub:")
                    .sessionFont(12)
                    .foregroundStyle(Theme.faint)
                Text(userCode)
                    .sessionMono(22, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                Link("Open github.com/login/device", destination: verificationURL)
                    .sessionFont(12)
            }
        case .signedIn:
            HStack {
                Label(
                    athleteProfile.githubLogin.map { "Signed in as \($0)" } ?? "Signed in",
                    systemImage: "checkmark.seal"
                )
                    .sessionFont(12)
                    .foregroundStyle(Theme.mobility)
                Spacer()
                Button("Sign out") { auth.signOut() }
                    .sessionFont(11)
                    .foregroundStyle(Theme.faint)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .sessionFont(11)
                    .foregroundStyle(Theme.matched)
                Button("Try again") { auth.signIn() }
                    .sessionFont(12)
            }
        }
    }

    private var locationFields: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                connectField("owner", text: $owner)
                connectField("repo", text: $repo)
            }
            HStack(spacing: 6) {
                connectField("branch", text: $branch)
                connectField("path", text: $path)
            }
        }
    }

    private func connectField(_ label: String, text: Binding<String>) -> some View {
        TextField(label, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .sessionMono(12)
            .padding(8)
            .background(Theme.card)
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(Theme.edge, lineWidth: 1) }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var checkSection: some View {
        HStack(spacing: 10) {
            Button {
                Task { await checkForUpdates() }
            } label: {
                if isChecking {
                    SwiftUI.ProgressView()
                } else {
                    Text("Check for updates")
                }
            }
            .buttonStyle(.bordered)
            .disabled(owner.isEmpty || repo.isEmpty || isChecking)

            if let pendingVersion {
                Button("Activate \(pendingVersion.shortHash)") { activatePending() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.matched)
            }
        }
    }

    private func checkForUpdates() async {
        guard let token = auth.token else {
            status = "Sign in first."
            return
        }
        isChecking = true
        defer { isChecking = false }
        pendingFiles = nil
        pendingVersion = nil
        do {
            let client = GitHubContentClient()
            guard let files = try await client.fetchContentFiles(at: location, token: token) else {
                status = "Up to date — nothing changed on GitHub."
                return
            }
            let set = try ContentImporter.load(files: ContentActivation.mergingBundledFiles(into: files))
            if set.version.combinedHash == ContentVersionStore.shared.activeSource?.hash {
                status = "Up to date — this version is already active."
                return
            }
            pendingFiles = files
            pendingVersion = set.version
            status = "\(files.count) files fetched: \(set.programs.count) programs, \(set.exercises.count) exercises. Validated."
        } catch let error as ContentValidationError {
            status = "Refused: \(error.description)"
        } catch {
            status = error.localizedDescription
        }
    }

    private func activatePending() {
        guard engine.phase == .notStarted || engine.phase == .complete else {
            status = "Finish the active session first — content can't change mid-workout."
            return
        }
        guard let files = pendingFiles else { return }
        do {
            let version = try ContentActivation.activate(files: files, origin: location.originDescription)
            status = "Active: \(version.shortHash) from \(location.originDescription)."
            pendingFiles = nil
            pendingVersion = nil
        } catch {
            status = "Activation failed: \(error.localizedDescription)"
        }
    }
}
