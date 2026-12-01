import Foundation

/// Finds a provider's CLI in the user's zsh environment and checks whether they are signed in (BUB-10).
///
/// One `zsh -l -i -c <script>` per provider, so PATH and env vars match the user's terminal (nvm,
/// Homebrew, ~/.local/bin). The script prints `__bg_<key>=<value>` lines; anything else ~/.zshrc
/// prints is ignored. Secret values are never printed: only whether a variable or file exists.
public enum ProviderDetection {
    /// Sign-in check outcome reported by the script.
    public enum SignIn: String, Equatable, Sendable {
        case yes, no, unknown
    }

    public struct Result: Equatable, Sendable {
        public var path: String?
        public var version: String?
        public var signIn: SignIn

        public init(path: String?, version: String?, signIn: SignIn) {
            self.path = path
            self.version = version
            self.signIn = signIn
        }

        /// "Can't tell" counts as Ready, so a working setup is never blocked.
        public func status(for id: ProviderID) -> ProviderStatus {
            guard let path, !path.isEmpty else { return ProviderStatus(id: id, state: .notInstalled) }
            return ProviderStatus(id: id, path: path, version: version, state: signIn == .no ? .notSignedIn : .ready)
        }
    }

    /// Env vars whose presence means "signed in" (checked with `[ -n "${VAR-}" ]`, never printed).
    static func credentialVariables(_ id: ProviderID) -> [String] {
        switch id {
        case .claude:
            return ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK",
                    "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"]
        case .codex:
            return ["CODEX_API_KEY", "CODEX_ACCESS_TOKEN"]
        case .gemini:
            return ["GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_GENAI_USE_VERTEXAI", "GOOGLE_GENAI_USE_GCA",
                    "GOOGLE_GEMINI_BASE_URL", "GOOGLE_APPLICATION_CREDENTIALS", "GEMINI_CLI_USE_COMPUTE_ADC", "CLOUD_SHELL"]
        case .terminal:
            return []
        }
    }

    /// The shell script for one provider.
    public static func script(for id: ProviderID) -> String {
        let exe = id.descriptor.executable
        let envCheck = credentialVariables(id).map { "[ -n \"${\($0)-}\" ] && SIGNED=yes" }.joined(separator: "; ")
        var s = """
        P=$(command -v \(exe) 2>/dev/null) || P=
        case "$P" in /*) ;; *) P= ;; esac
        printf '__bg_path=%s\\n' "$P"
        [ -n "$P" ] || exit 0
        V=$("$P" --version 2>/dev/null </dev/null | head -n 1)
        printf '__bg_version=%s\\n' "$V"
        SIGNED=unknown
        \(envCheck)

        """
        switch id {
        case .claude:
            // Subscription login: macOS Keychain item (attributes only, never the secret) or the
            // credentials file; API keys via settings.json's apiKeyHelper or the env vars above.
            s += """
            if [ "$SIGNED" != yes ]; then
              CD="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
              if security find-generic-password -s 'Claude Code-credentials' >/dev/null 2>&1; then SIGNED=yes
              elif [ -s "$CD/.credentials.json" ]; then SIGNED=yes
              elif grep -q '"oauthAccount"' "$HOME/.claude.json" 2>/dev/null; then SIGNED=yes
              elif grep -q '"apiKeyHelper"' "$CD/settings.json" 2>/dev/null; then SIGNED=yes
              else SIGNED=no
              fi
            fi

            """
        case .codex:
            // `codex login status`: exit 0 signed in, "Not logged in" + exit 1 when not.
            s += """
            if [ "$SIGNED" != yes ]; then
              OUT=$("$P" login status 2>&1 </dev/null); RC=$?
              if [ $RC -eq 0 ]; then SIGNED=yes
              elif printf '%s' "$OUT" | grep -qi 'not logged in'; then SIGNED=no
              fi
            fi

            """
        case .gemini:
            // No status command: an auth type chosen in settings.json, or cached Google login.
            s += """
            if [ "$SIGNED" != yes ]; then
              GD="${GEMINI_CLI_HOME:-$HOME}/.gemini"
              if grep -Eq '"(selectedType|selectedAuthType)"' "$GD/settings.json" 2>/dev/null; then SIGNED=yes
              elif [ -s "$GD/oauth_creds.json" ]; then SIGNED=yes
              elif [ "${GEMINI_FORCE_ENCRYPTED_FILE_STORAGE-}" = true ]; then SIGNED=unknown
              else SIGNED=no
              fi
            fi

            """
        case .terminal:
            break
        }
        s += "printf '__bg_signin=%s\\n' \"$SIGNED\"\n"
        return s
    }

    /// Parses the script's output. nil when it never got as far as the path line (shell failed).
    public static func parse(_ output: String) -> Result? {
        var values: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let r = line.range(of: "__bg_") else { continue }
            let rest = line[r.upperBound...]
            guard let eq = rest.firstIndex(of: "=") else { continue }
            values[String(rest[..<eq])] = String(rest[rest.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        }
        guard let path = values["path"] else { return nil }
        return Result(
            path: path.isEmpty ? nil : path,
            version: values["version"].flatMap(cleanVersion),
            signIn: values["signin"].flatMap(SignIn.init(rawValue:)) ?? .unknown
        )
    }

    /// "2.1.332 (Claude Code)" → "2.1.332"; "codex-cli 0.139.0" → "0.139.0"; "0.73.0" → "0.73.0".
    public static func cleanVersion(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let token = t.split(separator: " ").first { $0.first?.isNumber == true || ($0.first == "v" && $0.dropFirst().first?.isNumber == true) }
        guard let token else { return String(t.prefix(40)) }
        return String(token.drop { $0 == "v" })
    }
}
