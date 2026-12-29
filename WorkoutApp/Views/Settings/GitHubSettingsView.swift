import SwiftUI
import WorkoutCore
import WorkoutFlow

/// GitHub Connect — programs and exercise packs pull from a repo the
/// athlete owns; the app validates, then activates by content hash. The
/// app never writes definition files: editing happens on GitHub. Sign-in is the GitHub App device flow (no secret,
/// no scopes — repo access comes from installing the app on the repo).
struct GitHubSettingsView: View {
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
        SettingsPage(
            title: "GitHub",
            note: "Another place your program can come from: a project of your own on GitHub."
        ) {
            switch auth.phase {
            case .signedOut:
                CTAButton(title: "Sign in with GitHub") { auth.signIn() }
                    .padding(.top, 20)
            case .waitingForUser(let userCode, let verificationURL):
                SettingsSection("Enter this code on GitHub") {
                    SettingsRow(title: userCode) {}
                        .textSelection(.enabled)
                    SettingsWebLink(title: "Open GitHub", symbol: "arrow.up.right", url: verificationURL)
                }
            case .failed(let message):
                SettingsNote(message)
                    .padding(.top, 20)
                CTAButton(title: "Try again") { auth.signIn() }
                    .padding(.top, 8)
            case .signedIn:
                signedIn
            }
        }
    }

    @ViewBuilder private var signedIn: some View {
        SettingsSection("Where your program is") {
            SettingsField(title: "Owner", text: $owner)
            SettingsField(title: "Project", text: $repo)
            SettingsField(title: "Branch", text: $branch)
            SettingsField(title: "Folder", text: $path)
        }
        SettingsSection(footer: status) {
            Button {
                Task { await checkForUpdates() }
            } label: {
                SettingsRow(title: "Check for a new program", symbol: "arrow.clockwise") {
                    if isChecking { SwiftUI.ProgressView() }
                }
            }
            .buttonStyle(SettingsRowStyle())
            .disabled(owner.isEmpty || repo.isEmpty || isChecking)
            if pendingVersion != nil {
                Button {
                    activatePending()
                } label: {
                    SettingsRow("Use the new program", symbol: "checkmark")
                }
                .buttonStyle(SettingsRowStyle())
            }
        }
        SettingsSection(footer: athleteProfile.githubLogin.map { "Signed in as \($0)." }) {
            Button {
                auth.signOut()
            } label: {
                SettingsRow("Sign out", titleColor: Theme.missed)
            }
            .buttonStyle(SettingsRowStyle())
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
