import Foundation
import PuttCore

/// Players and what they've played, on disk: Application Support/Putt In Work/Players/
///   players.json              the roster and who's playing
///   <player id>/Rounds/*.json one RoundRecord per round, rewritten after every putt
///   <player id>/Sessions/     that player's putts (JSON + CSV per session), as SessionStore writes them
/// The first launch with players makes "Player 1" (rename it on the Mac) and gives it everything
/// saved before players existed (the old Sessions folder), so no history is lost.
enum PlayerStore {
    static var root: URL { CalibrationStore.directory.appendingPathComponent("Players", isDirectory: true) }
    private static var rosterURL: URL { root.appendingPathComponent("players.json") }
    /// The player who inherits the files from before players existed.
    private static let legacyKey = "players.legacyOwner"
    static var legacySessions: URL { CalibrationStore.directory.appendingPathComponent("Sessions", isDirectory: true) }

    static func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func sessions(_ id: UUID) -> URL { folder(id).appendingPathComponent("Sessions", isDirectory: true) }
    static func rounds(_ id: UUID) -> URL { folder(id).appendingPathComponent("Rounds", isDirectory: true) }

    static func loadRoster() -> PlayerRoster {
        if let data = try? Data(contentsOf: rosterURL), let r = try? decoder.decode(PlayerRoster.self, from: data) {
            return r
        }
        let first = Player(name: "Player 1")
        let r = PlayerRoster(first: first)
        UserDefaults.standard.set(first.id.uuidString, forKey: legacyKey)
        _ = saveRoster(r)
        return r
    }

    /// nil when saved, else what went wrong.
    static func saveRoster(_ r: PlayerRoster) -> String? {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try encoder.encode(r).write(to: rosterURL, options: .atomic)
            return nil
        } catch {
            return "Couldn't save the players: \(error.localizedDescription)"
        }
    }

    static func games(_ id: UUID) -> URL { folder(id).appendingPathComponent("Games", isDirectory: true) }

    /// A game's result in each (saved) player's Games folder, rewritten as the game goes.
    static func saveGame(_ g: GameRecord, for player: UUID) -> String? {
        do {
            let dir = games(player)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let name = "\(f.string(from: g.playedAt)) \(g.game) \(g.id.uuidString.prefix(8)).json"
            try encoder.encode(g).write(to: dir.appendingPathComponent(name), options: .atomic)
            return nil
        } catch {
            return "Couldn't save the game: \(error.localizedDescription)"
        }
    }

    /// Quit (build 79): a round or game that was quit leaves nothing behind.
    static func deleteRound(id: UUID, player: UUID) { deleteFiles(in: rounds(player), id: id) }
    static func deleteGame(id: UUID, player: UUID) { deleteFiles(in: games(player), id: id) }

    private static func deleteFiles(in dir: URL, id: UUID) {
        let tag = String(id.uuidString.prefix(8))
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for u in files where u.pathExtension == "json" && u.deletingPathExtension().lastPathComponent.hasSuffix(tag) {
            try? FileManager.default.removeItem(at: u)
        }
    }

    static func loadGames(_ id: UUID) -> [GameRecord] {
        let dir = games(id)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(GameRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.playedAt < $1.playedAt }
    }

    static func saveRound(_ r: RoundRecord) -> String? {
        do {
            let dir = rounds(r.playerID)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try encoder.encode(r).write(to: dir.appendingPathComponent(fileName(r)), options: .atomic)
            return nil
        } catch {
            return "Couldn't save the round: \(error.localizedDescription)"
        }
    }

    private static func fileName(_ r: RoundRecord) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let course = r.course.replacingOccurrences(of: "/", with: "-")
        return "\(f.string(from: r.startedAt)) \(course) \(r.id.uuidString.prefix(8)).json"
    }

    private static func isLegacyOwner(_ id: UUID) -> Bool {
        UserDefaults.standard.string(forKey: legacyKey) == id.uuidString
    }

    /// Every round saved for the player (any thread).
    static func loadRounds(_ id: UUID) -> [RoundRecord] {
        var out: [RoundRecord] = jsonFiles(in: rounds(id)).compactMap { u in
            (try? Data(contentsOf: u)).flatMap { try? decoder.decode(RoundRecord.self, from: $0) }
        }
        if isLegacyOwner(id) {
            // "<date> round <course>.json": a finished round's summary, before players.
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH.mm.ss"
            for u in jsonFiles(in: legacySessions) where u.lastPathComponent.contains(" round ") {
                let parts = u.deletingPathExtension().lastPathComponent.components(separatedBy: " round ")
                guard parts.count == 2, let date = f.date(from: parts[0]), let data = try? Data(contentsOf: u),
                      let s = try? decoder.decode(RoundSummary.self, from: data) else { continue }
                out.append(RoundRecord(playerID: id, startedAt: date, updatedAt: date, course: parts[1], stimpFt: 0,
                                       gimmeFt: 0, holes: [], finished: true, summary: s))
            }
        }
        return out
    }

    /// Every putt saved for the player (any thread).
    static func loadPutts(_ id: UUID) -> [PuttRecord] {
        var dirs = [sessions(id)]
        if isLegacyOwner(id) { dirs.append(legacySessions) }
        var out: [PuttRecord] = []
        for d in dirs {
            for u in jsonFiles(in: d) where !u.lastPathComponent.contains(" reads") && !u.lastPathComponent.contains(" round ") {
                if let data = try? Data(contentsOf: u), let rs = try? decoder.decode([PuttRecord].self, from: data) {
                    out += rs
                }
            }
        }
        return out.sorted { $0.time < $1.time }
    }

    private static func jsonFiles(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
