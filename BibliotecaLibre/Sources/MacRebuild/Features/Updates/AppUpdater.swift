import AppKit
import Observation

@MainActor @Observable final class AppUpdater {
    static let shared = AppUpdater()
    var channel: UpdateChannel {
        didSet {
            defaults.set(channel.rawValue, forKey: "updates.channel")
            generation += 1; task?.cancel(); task = nil; isBusy = false
            available = nil; prepared?.discard(); prepared = nil; defaults.removeObject(forKey: "updates.pending"); status = ""; lastChecked = nil
            prompt = nil; restartWhenReady = false
        }
    }
    var automaticChecks: Bool { didSet { defaults.set(automaticChecks, forKey: "updates.checks") } }
    var automaticInstall: Bool { didSet { defaults.set(automaticInstall, forKey: "updates.install") } }
    private(set) var isBusy = false
    private(set) var status = ""
    private(set) var available: GitHubRelease?
    private(set) var prepared: PreparedUpdate?
    private(set) var lastChecked: Date?
    var showsPanel = false
    /// Launch-time suggestion with the release changelog; nil when nothing is pending.
    var prompt: UpdatePrompt?
    private(set) var restartWhenReady = false
    var restartAfterInstall = false
    let installedVersion: String
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let service: GitHubUpdateService
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var promptedTags: Set<String> = []
    private var skippedTag: String? {
        get { defaults.string(forKey: "updates.skipped") }
        set { if let newValue { defaults.set(newValue, forKey: "updates.skipped") } else { defaults.removeObject(forKey: "updates.skipped") } }
    }
    init(defaults: UserDefaults = .standard, service: GitHubUpdateService = GitHubUpdateService(), bundle: Bundle = .main) {
        self.defaults = defaults; self.service = service
        installedVersion = bundle.object(forInfoDictionaryKey: "LibronXReleaseVersion") as? String ??
            bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"
        let bundledChannel = bundle.object(forInfoDictionaryKey: "LibronXUpdateChannel") as? String ?? "stable"
        channel = UpdateChannel(rawValue: defaults.string(forKey: "updates.channel") ?? bundledChannel) ?? .stable
        automaticChecks = defaults.object(forKey: "updates.checks") == nil ? true : defaults.bool(forKey: "updates.checks")
        automaticInstall = defaults.object(forKey: "updates.install") == nil ? true : defaults.bool(forKey: "updates.install")
        if let data = defaults.data(forKey: "updates.pending"), let pending = try? JSONDecoder().decode(PreparedUpdate.self, from: data) {
            if pending.installedApp == bundle.bundleURL, FileManager.default.fileExists(atPath: pending.stagedApp.path) {
                prepared = pending; status = "La actualización está lista para instalar."
            } else {
                let result = try? String(contentsOf: pending.workDirectory.appendingPathComponent("result.txt"), encoding: .utf8)
                if let result, result.trimmingCharacters(in: .whitespacesAndNewlines) != "installed" {
                    status = "No se pudo instalar la actualización. Se conservó la aplicación anterior."
                }
                defaults.removeObject(forKey: "updates.pending")
            }
        }
        if let error = defaults.string(forKey: "updates.lastInstallError") {
            status = error; defaults.removeObject(forKey: "updates.lastInstallError")
        }
    }
    func startMonitoring() {
        guard monitor == nil else { return }
        // A staged update from an earlier session is offered again at launch.
        if let prepared, prepared.tag != skippedTag { present(tag: prepared.tag, notes: prepared.notes, url: nil, date: nil) }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                if let self, self.automaticChecks { self.check(userInitiated: false, announce: true) }
                do { try await Task.sleep(for: .seconds(21_600)) } catch { return }
            }
        }
    }
    /// `announce` is used by automatic checks: a newer release opens the changelog prompt.
    func check(userInitiated: Bool = true, announce: Bool = false) {
        if userInitiated { showsPanel = true }
        guard !isBusy, prepared == nil else { return }
        guard let installed = ReleaseVersion(installedVersion) else { status = "La versión instalada no es válida."; return }
        isBusy = true; status = "Buscando actualizaciones…"
        let selectedChannel = channel, token = generation
        task = Task {
            do {
                let releases = try await service.releases()
                try Task.checkCancellation()
                guard token == generation else { return }
                lastChecked = Date()
                available = GitHubRelease.newest(in: releases, channel: selectedChannel, installed: installed)
                isBusy = false
                if let release = available {
                    status = "Hay una actualización disponible."
                    let skipped = release.tag_name == skippedTag
                    if announce && !skipped { present(release) }
                    if automaticInstall && (!skipped || userInitiated) { download() }
                } else {
                    status = selectedChannel == .stable && !releases.contains(where: { !$0.draft && !$0.prerelease })
                        ? "Todavía no hay versiones Stable publicadas."
                        : "Libron-X está actualizado en este canal."
                }
            } catch {
                guard token == generation else { return }
                isBusy = false
                if !Task.isCancelled { status = error.localizedDescription }
            }
        }
    }
    func download() {
        guard !isBusy, let available else { return }
        isBusy = true; status = "Descargando y verificando la actualización…"
        let token = generation
        task = Task {
            do {
                let result = try await service.prepare(available, installedApp: Bundle.main.bundleURL)
                guard token == generation, !Task.isCancelled else { result.discard(); return }
                prepared = result; defaults.set(try JSONEncoder().encode(result), forKey: "updates.pending"); isBusy = false
                status = automaticInstall ? "La actualización se instalará al cerrar Libron-X." : "La actualización está lista para instalar."
                if restartWhenReady { installAndRestart() }
            } catch {
                guard token == generation else { return }
                isBusy = false; restartWhenReady = false
                if !Task.isCancelled { status = error.localizedDescription }
            }
        }
    }
    func cancel() {
        generation += 1; task?.cancel(); task = nil; isBusy = false; restartWhenReady = false
        status = "Actualización cancelada."
    }
    // MARK: Launch prompt
    private func present(_ release: GitHubRelease) {
        present(tag: release.tag_name, notes: release.body, url: release.html_url, date: release.publishedDate, title: release.name)
    }
    private func present(tag: String, notes: String?, url: URL?, date: Date?, title: String? = nil) {
        guard !promptedTags.contains(tag) else { return }
        promptedTags.insert(tag)
        prompt = UpdatePrompt(tag: tag, title: title, notes: notes, releaseURL: url, publishedAt: date)
    }
    /// Downloads (when needed), installs and relaunches as soon as the verified bundle is staged.
    func updateNow() {
        if skippedTag == prompt?.tag { skippedTag = nil }
        if prepared != nil { installAndRestart(); return }
        restartWhenReady = true
        if !isBusy { download() }
        if !isBusy && prepared == nil { restartWhenReady = false }
    }
    func postpone() {
        prompt = nil
        if restartWhenReady && isBusy { restartWhenReady = false }
    }
    /// Never prompts again for this release; a staged copy of it is discarded.
    func skip() {
        guard let tag = prompt?.tag else { return }
        skippedTag = tag; prompt = nil
        if restartWhenReady { cancel() }
        if let prepared, prepared.tag == tag {
            prepared.discard(); self.prepared = nil; defaults.removeObject(forKey: "updates.pending")
            status = "Has omitido esta versión."
        }
    }
    func installAndRestart() {
        guard prepared != nil else { return }
        restartWhenReady = false; prompt = nil
        restartAfterInstall = true
        NSApplication.shared.terminate(nil)
        // terminate may be cancelled by workspace preservation; never leave a
        // restart intent behind for a later unrelated normal quit.
        restartAfterInstall = false
    }
    /// Called only after the normal workspace-save termination gate succeeds.
    func willTerminate() {
        task?.cancel(); monitor?.cancel()
        guard let prepared, automaticInstall || restartAfterInstall else { return }
        do {
            try prepared.launchAfterExit(pid: ProcessInfo.processInfo.processIdentifier, restart: restartAfterInstall)
        } catch {
            // Remain recoverable: no replacement has happened. Persist a visible
            // diagnostic for the next launch rather than silently claiming success.
            defaults.set(error.localizedDescription, forKey: "updates.lastInstallError")
        }
    }
}

struct UpdatePrompt: Identifiable, Equatable {
    var id: String { tag }
    let tag: String
    let title: String?
    let notes: String?
    let releaseURL: URL?
    let publishedAt: Date?
    var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }
}
