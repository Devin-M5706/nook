import Foundation

/// The AppleScript Nook sends to Spotify, and the pure parser for the read script's output.
///
/// Everything here is free of AppKit and side effects so it can be unit-tested without
/// Spotify installed.
public enum SpotifyScript {
    /// Prefix on every read result, so a stray string can never parse as a snapshot.
    public static let marker = "NOOK1"
    /// ASCII unit separator: never appears in track metadata in practice.
    public static let separator: Character = "\u{1F}"
    /// Number of fields in a "running" read result, marker included.
    static let runningFieldCount = 12

    /// One round trip returns every field the island needs:
    /// `NOOK1 US state US name US artist US album US id US artworkURL US durationMs US
    ///  positionMs US volume US shuffling US repeating`, or `NOOK1 US notrunning`.
    ///
    /// Numbers are produced as integers (position is rounded to ms) so the output never
    /// depends on the user's locale decimal separator. Every property read is wrapped in
    /// its own `try`: a stopped player has no current track, and ads/podcasts lack some
    /// properties. `with timeout` keeps a hung Spotify from blocking the queue for 2 min.
    /// Variable names avoid `st`, which AppleScript parses as an ordinal suffix.
    public static let readSource = """
    if application "Spotify" is running then
    	set US to character id 31
    	set pState to "stopped"
    	set vol to 0
    	set shuf to false
    	set rept to false
    	set posMs to 0
    	set nm to ""
    	set ar to ""
    	set al to ""
    	set tid to ""
    	set art to ""
    	set dur to 0
    	with timeout of 3 seconds
    		tell application "Spotify"
    			try
    				set pState to (player state as string)
    			end try
    			try
    				set vol to sound volume
    			end try
    			try
    				set shuf to shuffling
    			end try
    			try
    				set rept to repeating
    			end try
    			try
    				set posMs to round ((player position) * 1000)
    			end try
    			try
    				set t to current track
    				try
    					set nm to name of t
    				end try
    				try
    					set ar to artist of t
    				end try
    				try
    					set al to album of t
    				end try
    				try
    					set tid to id of t
    				end try
    				try
    					set art to artwork url of t
    				end try
    				try
    					set dur to duration of t
    				end try
    			end try
    		end tell
    	end timeout
    	if nm is missing value then set nm to ""
    	if ar is missing value then set ar to ""
    	if al is missing value then set al to ""
    	if tid is missing value then set tid to ""
    	if art is missing value then set art to ""
    	if dur is missing value then set dur to 0
    	if vol is missing value then set vol to 0
    	return "NOOK1" & US & pState & US & nm & US & ar & US & al & US & tid & US & art & US & ((dur as integer) as string) & US & ((posMs as integer) as string) & US & ((vol as integer) as string) & US & (shuf as string) & US & (rept as string)
    else
    	return "NOOK1" & (character id 31) & "notrunning"
    end if
    """

    /// Wrap a command so it can never launch Spotify, and can't hang the queue.
    public static func command(_ body: String) -> String {
        """
        if application "Spotify" is running then
        	with timeout of 3 seconds
        		tell application "Spotify" to \(body)
        	end timeout
        end if
        """
    }

    public static let playPause = command("playpause")
    public static let nextTrack = command("next track")
    public static let previousTrack = command("previous track")
    public static let toggleShuffle = command("set shuffling to not shuffling")
    public static let toggleRepeat = command("set repeating to not repeating")

    /// `set player position to`, formatted with a "." decimal regardless of locale
    /// (AppleScript source always uses ".").
    public static func seek(to seconds: TimeInterval) -> String {
        let s = max(0, seconds.isFinite ? seconds : 0)
        return command("set player position to " + String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), s))
    }

    public static func setVolume(_ volume: Int) -> String {
        command("set sound volume to \(min(100, max(0, volume)))")
    }

    // MARK: Parsing

    /// Parse the read script's output. nil for anything malformed (wrong marker, wrong
    /// field count, unknown player state); `.notRunning` for the not-running sentinel.
    public static func parse(_ output: String, capturedAt: Date) -> PlayerSnapshot? {
        // Only strip line endings: osascript appends "\n", and titles may legitimately
        // end in spaces (the last field is a boolean anyway).
        var text = Substring(output)
        while let last = text.last, last.isNewline { text = text.dropLast() }

        let fields = text.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        guard fields.first == marker else { return nil }
        if fields.count == 2 && fields[1] == "notrunning" { return .notRunning }
        guard fields.count == runningFieldCount else { return nil }

        guard let state = parseState(fields[1]) else { return nil }
        let name = fields[2], artist = fields[3], album = fields[4], id = fields[5]
        let artwork = parseURL(fields[6])
        let durationMs = parseNumber(fields[7]) ?? 0
        let positionMs = parseNumber(fields[8]) ?? 0
        let volume = Int((parseNumber(fields[9]) ?? 0).rounded())
        let shuffling = parseBool(fields[10])
        let repeating = parseBool(fields[11])

        var track: Track?
        if !(id.isEmpty && name.isEmpty) {
            track = Track(id: id, title: name, artist: artist, album: album,
                          artworkURL: artwork, duration: max(0, durationMs / 1000))
        }
        let position = track == nil ? 0 : max(0, positionMs / 1000)

        return PlayerSnapshot(isRunning: true, state: state, track: track, position: position,
                              capturedAt: capturedAt, volume: min(100, max(0, volume)),
                              shuffling: shuffling, repeating: repeating)
    }

    static func parseState(_ s: String) -> PlaybackState? {
        let t = s.trimmingCharacters(in: .whitespaces)
        // Raw four-char codes if terminology wasn't resolved (case-sensitive).
        switch t {
        case "kPSP": return .playing
        case "kPSp": return .paused
        case "kPSS": return .stopped
        default: break
        }
        switch t.lowercased() {
        case "playing": return .playing
        case "paused": return .paused
        case "stopped": return .stopped
        default: return nil
        }
    }

    static func parseURL(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t != "missing value", let url = URL(string: t),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http"
        else { return nil }
        return url
    }

    /// Integers normally; tolerates a locale comma decimal just in case.
    static func parseNumber(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let d = Double(t), d.isFinite { return d }
        if let d = Double(t.replacingOccurrences(of: ",", with: ".")), d.isFinite { return d }
        return nil
    }

    static func parseBool(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespaces).lowercased() == "true"
    }
}
