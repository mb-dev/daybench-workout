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
            CardHeader(title: "GitHub", subtitle: "Another place your program can come from")
            VStack(alignment: .leading, spacing: 10) {
                authSection
                if case .signedIn = auth.phase {
                    locationFields
                    checkSection
                }
                if let status {
                    Text(status)
                        .sessionFont(13)
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var authSection: some View {
        switch auth.phase {
        case .signedOut:
            Button("Sign in with GitHub") { auth.signIn() }
                .buttonStyle(.app(.second))
        case .waitingForUser(let userCode, let verificationURL):
            VStack(alignment: .leading, spacing: 6) {
                Text("Enter this code on GitHub:")
                    .sessionFont(13)
                    .foregroundStyle(Theme.faint)
                Text(userCode)
                    .sessionMono(22, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                Link("Open github.com/login/device", destination: verificationURL)
                    .sessionFont(13)
            }
        case .signedIn:
            HStack {
                Label(
                    athleteProfile.githubLogin.map { "Signed in as \($0)" } ?? "Signed in",
                    systemImage: "checkmark.seal"
                )
                    .sessionFont(13)
                    .foregroundStyle(Theme.beat)
                Spacer()
                Button("Sign out") { auth.signOut() }
                    .buttonStyle(.app(.quiet, fillsWidth: false))
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .sessionFont(13)
                    .foregroundStyle(Theme.matched)
                Button("Try again") { auth.signIn() }
                    .buttonStyle(.app(.second, isCompact: true, fillsWidth: false))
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
                    Text("Check for a new program")
                }
            }
            .buttonStyle(.app(.second))
            .disabled(owner.isEmpty || repo.isEmpty || isChecking)

            if pendingVersion != nil {
                Button("Use it") { activatePending() }
                    .buttonStyle(.app(.second))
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
                status = "Nothing new on GitHub."
                return
            }
            let set = try ContentImporter.load(files: ContentActivation.mergingBundledFiles(into: files))
            if set.version.combinedHash == ContentVersionStore.shared.activeSource?.hash {
                status = "You already have the newest one."
                return
            }
            pendingFiles = files
            pendingVersion = set.version
            status = "A new version is ready: \(set.programs.count) program\(set.programs.count == 1 ? "" : "s"), \(set.exercises.count) exercises."
        } catch let error as ContentValidationError {
            status = "Not usable: \(error.description)"
        } catch {
            status = error.localizedDescription
        }
    }

    private func activatePending() {
        guard engine.phase == .notStarted || engine.phase == .complete else {
            status = "Finish your workout first."
            return
        }
        guard let files = pendingFiles else { return }
        do {
            _ = try ContentActivation.activate(files: files, origin: location.originDescription)
            status = "You are now on the program from GitHub."
            pendingFiles = nil
            pendingVersion = nil
        } catch {
            status = "Not saved: \(error.localizedDescription)"
        }
    }
}
