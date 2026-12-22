import AppKit
import PuttCore
import SwiftUI

/// A player's saved rounds and putts, read from disk for the stats screen.
struct PlayerData {
    var history: PlayerHistory
    var putts: [PuttRecord]
}

/// The stats screen's Putting filters, cycled with ←/→.
struct ProfileFilter {
    var label: String
    var source: PuttStats.Source
    var days: Int?

    static let all: [ProfileFilter] = [
        ProfileFilter(label: "All putts · all time", source: .all, days: nil),
        ProfileFilter(label: "All putts · last 30 days", source: .all, days: 30),
        ProfileFilter(label: "All putts · last 7 days", source: .all, days: 7),
        ProfileFilter(label: "Rounds only", source: .rounds, days: nil),
        ProfileFilter(label: "Practice only", source: .practice, days: nil),
    ]
}

/// What the stats screen shows, as plain values (the CI snapshot renders it too).
struct ProfileScreenModel {
    var players: [Player]
    /// Each player's putter, in player order (build 82).
    var putterNames: [String] = []
    /// The highlighted player's putter: what the camera has learned of it.
    var putterNote = ""
    var highlighted: Int
    var currentID: UUID
    var putting: Bool
    var filterLabel: String
    /// nil while the highlighted player's files load.
    var history: PlayerHistory?
    var stats: PuttStats?
}

struct ProfileActions {
    var back: () -> Void
    var highlight: (Int) -> Void
    var playAs: (Int) -> Void
    var tab: (Bool) -> Void
    var filter: () -> Void
    var add: () -> Void = {}
    var rename: (Int) -> Void = { _ in }
    var remove: (Int) -> Void = { _ in }
    var cyclePutter: (Int) -> Void = { _ in }
    var addPutter: (Int) -> Void = { _ in }
    var renamePutter: (Int) -> Void = { _ in }
    var checkPutter: (Int) -> Void = { _ in }
    var export: () -> Void = {}
}

/// Adding, renaming or removing a player on the TV (owner, build 79: set up players in the app,
/// not only in the Mac window).
struct PlayerEdit {
    /// nil = adding a new player.
    var renaming: UUID?
    /// Set = asking to remove this player (no typing).
    var removing: UUID?
    var text = ""
    var error: String?
    /// Only a message (e.g. can't remove the last player): Return or Esc closes it.
    var noticeOnly = false
    /// A putter's name, not a player's (build 82); `renaming` / `removing` are putter ids then.
    var forPutter = false

    var title: String {
        if removing != nil { return "Remove \(text)?" }
        if forPutter { return renaming == nil ? "New putter" : "Rename putter" }
        return renaming == nil ? "New player" : "Rename player"
    }
}

extension PlayController {
    // MARK: Saving

    /// The round as it stands, saved for each of its players (guests aren't saved).
    func saveRoundRecords() {
        guard let g = group else { return }
        var note: String?
        for (i, seat) in roundSeats.enumerated() where i < g.rounds.count && seat.player.id != GameSetup.guestID {
            let rec = RoundRecord(round: g.rounds[i], distancesM: holeDistancesM, id: seat.recordID, playerID: seat.player.id,
                                  startedAt: roundStartedAt)
            if let e = PlayerStore.saveRound(rec) { note = e }
            profileData[seat.player.id] = nil  // read again next time the stats screen opens
        }
        playerNote = note
    }

    // MARK: Managing players (Mac panel)

    /// nil when done, else why not.
    @discardableResult
    func addPlayer(_ name: String) -> String? {
        var r = roster
        switch r.add(name: name) {
        case .failure(let e): return e.description
        case .success: return commit(r)
        }
    }

    @discardableResult
    func renamePlayer(_ id: UUID, to name: String) -> String? {
        var r = roster
        switch r.rename(id, to: name) {
        case .failure(let e): return e.description
        case .success: return commit(r)
        }
    }

    @discardableResult
    func removePlayer(_ id: UUID) -> String? {
        var r = roster
        let wasCurrent = r.currentID == id
        switch r.remove(id) {
        case .failure(let e): return e.description
        case .success:
            if wasCurrent { return switchPlayer(to: r.current.id, roster: r) }
            return commit(r)
        }
    }

    private func commit(_ r: PlayerRoster) -> String? {
        roster = r
        profileIndex = min(profileIndex, r.players.count - 1)
        let note = PlayerStore.saveRoster(r)
        playerNote = note
        return note
    }

    /// Someone else steps up. A round in progress stays saved for whoever was playing it (half a
    /// round counts its finished holes); the new player starts fresh from the menu.
    @discardableResult
    func switchPlayer(to id: UUID, roster given: PlayerRoster? = nil) -> String? {
        var r = given ?? roster
        let same = r.currentID == id && given == nil
        r.select(id)
        let note = commit(r)
        guard !same else { return note }
        if group != nil { saveRoundRecords() }
        newPlayerSession()
        return note
    }

    // MARK: Managing players (TV)

    func beginAddPlayer() {
        playerEdit = PlayerEdit()
        focusTV()
    }

    func beginRename(_ i: Int) {
        guard roster.players.indices.contains(i) else { return }
        let p = roster.players[i]
        playerEdit = PlayerEdit(renaming: p.id, text: p.name)
        focusTV()
    }

    func beginRemove(_ i: Int) {
        guard roster.players.indices.contains(i) else { return }
        guard roster.players.count > 1 else {
            playerEdit = PlayerEdit(error: "Someone has to be left to play.", noticeOnly: true)
            return
        }
        let p = roster.players[i]
        playerEdit = PlayerEdit(removing: p.id, text: p.name)
    }

    /// Return in the name box, or the panel's Save / Add / Remove.
    func commitPlayerEdit() {
        guard let e = playerEdit else { return }
        if e.noticeOnly {
            playerEdit = nil
            return
        }
        if e.forPutter {
            commitPutterEdit(e)
            return
        }
        let note: String?
        if let id = e.removing {
            note = removePlayer(id)
        } else if let id = e.renaming {
            note = renamePlayer(id, to: e.text)
        } else {
            note = addPlayer(e.text)
            if note == nil {
                profileIndex = roster.players.count - 1
                loadProfileData()
            }
        }
        if let note {
            playerEdit?.error = note
        } else {
            playerEdit = nil
            window?.makeFirstResponder(nil)
        }
    }

    func cancelPlayerEdit() {
        playerEdit = nil
        window?.makeFirstResponder(nil)
    }

    /// Typing goes to the TV: its window takes the keyboard.
    func focusTV() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Stats screen

    func openProfiles() {
        menuOpen = false
        scorecardOpen = false
        numbersOpen = false
        profileOpen = true
        profileIndex = roster.players.firstIndex { $0.id == roster.currentID } ?? 0
        loadProfileData()
        showCurrent()
    }

    func closeProfiles() {
        playerEdit = nil
        exportPicker = nil
        profileOpen = false
        openMenu()
    }

    func profileMove(by d: Int) {
        let n = roster.players.count
        guard n > 0 else { return }
        profileIndex = (profileIndex + d % n + n) % n
        loadProfileData()
    }

    func profileNextFilter(back: Bool = false) {
        let n = ProfileFilter.all.count
        profileFilter = (profileFilter + (back ? n - 1 : 1)) % n
        if !profilePutting { profilePutting = true }
    }

    /// Return on the stats screen: play as the highlighted player, back to the menu.
    func profileChoose() {
        guard profileIndex < roster.players.count else { return }
        switchPlayer(to: roster.players[profileIndex].id)
        closeProfiles()
    }

    private func loadProfileData() {
        guard profileIndex < roster.players.count else { return }
        let id = roster.players[profileIndex].id
        guard profileData[id] == nil else { return }
        Task { [weak self] in
            let data: PlayerData = await Task.detached(priority: .userInitiated) {
                PlayerData(history: PlayerHistory(rounds: PlayerStore.loadRounds(id)), putts: PlayerStore.loadPutts(id))
            }.value
            self?.profileData[id] = data
        }
    }

    var profileScreen: ProfileScreenModel? {
        guard profileOpen, !roster.players.isEmpty else { return nil }
        let i = min(profileIndex, roster.players.count - 1)
        let f = ProfileFilter.all[profileFilter % ProfileFilter.all.count]
        let data = profileData[roster.players[i].id]
        let since = f.days.map { Date().addingTimeInterval(-Double($0) * 86_400) }
        let putter = rack.putter(for: roster.players[i].id)
        return ProfileScreenModel(players: roster.players, putterNames: roster.players.map { rack.putter(for: $0.id).name },
                                  putterNote: Self.putterNote(putter), highlighted: i, currentID: roster.currentID,
                                  putting: profilePutting, filterLabel: f.label, history: data?.history,
                                  stats: data.map { PuttStats(records: $0.putts, source: f.source, since: since) })
    }

    var profileActions: ProfileActions {
        ProfileActions(back: { [weak self] in self?.closeProfiles() },
                       highlight: { [weak self] i in
                           guard let self else { return }
                           self.profileIndex = i
                           self.loadProfileData()
                       },
                       playAs: { [weak self] i in
                           guard let self else { return }
                           self.profileIndex = i
                           self.profileChoose()
                       },
                       tab: { [weak self] on in self?.profilePutting = on },
                       filter: { [weak self] in self?.profileNextFilter() },
                       add: { [weak self] in self?.beginAddPlayer() },
                       rename: { [weak self] i in self?.beginRename(i) },
                       remove: { [weak self] i in self?.beginRemove(i) },
                       cyclePutter: { [weak self] i in self?.cyclePutter(i) },
                       addPutter: { [weak self] i in self?.beginAddPutter(i) },
                       renamePutter: { [weak self] i in self?.beginRenamePutter(i) },
                       checkPutter: { [weak self] i in self?.openPutterCheck(i) },
                       export: { [weak self] in self?.openExport() })
    }
}
