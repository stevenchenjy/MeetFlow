import Foundation
import Testing

@testable import amanu

/// These tests use no real CLI, user configuration, credentials or network.
struct CodexClientTests {
    @Test("The subscription login must be unambiguous in either output stream")
    func requiresChatGPT() {
        let ok = "Logged in using ChatGPT\n"
        for (status, out, err, accepted) in [
            (0, "", ok, true), (0, ok, "", true), (1, ok, "", false),
            (0, "", "Logged in using an API key - sk-xxx\n", false),
            (0, "", "Logged in using access token\n", false),
            (0, ok, "Logged in using an API key - sk-xxx", false),
            (0, "", "", false), (0, "Not logged in", "", false),
        ] {
            let result = Subprocess.Output(
                status: Int32(status), stdout: Data(out.utf8), stderr: Data(err.utf8))
            #expect(LLMBackend.codexUsesChatGPT(result) == accepted)
        }
    }

    @Test("Exec has no user config, shell, plugins, search or persistence")
    func codexArgumentsArePinned() {
        let output = URL(fileURLWithPath: "/tmp/answer.txt")
        let args = LLMBackend.codexArguments(output: output)
        #expect(args.first == "exec")
        #expect(Array(args.suffix(3)) == ["--output-last-message", output.path, "-"])
        #expect(args.contains("--ephemeral"))
        #expect(args.contains("--ignore-user-config"))
        #expect(!args.contains("--model"))
        let pairs = zip(args, args.dropFirst()).map { "\($0.0) \($0.1)" }
        for pair in [
            "--sandbox read-only", #"-c model_provider="openai""#,
            #"-c cli_auth_credentials_store="file""#, #"-c approval_policy="never""#,
            #"-c web_search="disabled""#, #"-c history.persistence="none""#,
            "--disable apps", "--disable plugins", "--disable hooks", "--disable shell_tool",
            "--disable multi_agent", "--disable computer_use", "--disable browser_use",
        ] {
            #expect(pairs.contains(pair))
        }
        let custom = LLMBackend.codexArguments(output: output, model: "test-model", effort: "low")
        #expect(Array(custom.dropLast(3).suffix(4)) == [
            "--model", "test-model", "-c", #"model_reasoning_effort="low""#,
        ])
    }

    @Test("Provider credentials and base URLs are never passed to the CLI")
    func minimalEnvironment() {
        let home = Home(url: URL(fileURLWithPath: "/tmp/fake-home"), environment: [
            "OPENAI_API_KEY": "not-a-key", "CODEX_API_KEY": "not-a-key",
            "OPENAI_BASE_URL": "https://example.invalid", "CODEX_ACCESS_TOKEN": "not-a-key",
            "CODEX_HOME": "/tmp/fake-auth", "BASH_ENV": "not-a-key",
        ], discoversTools: false, languageModels: { _ in [] })
        let prefix = Home.$scoped.withValue(home) {
            LLMBackend.codexEnvironment(path: "/tmp/fake-bin/codex")
        }
        #expect(prefix.first == "-i")
        #expect(prefix.contains("HOME=/tmp/fake-home"))
        #expect(prefix.contains("CODEX_HOME=/tmp/fake-auth"))
        #expect(!prefix.contains { $0.contains("not-a-key") || $0.contains("example.invalid") })
    }

    @Test("CLI failures keep retry classification without leaking the transcript into logs")
    func scrubErrors() {
        let secret = "Only in the meeting"
        let quota = Subprocess.Output(
            status: 1, stdout: Data(secret.utf8), stderr: Data("usage limit reached".utf8))
        let error = LLMBackend.codexFailure(quota, input: secret)
        #expect(error.isUsageLimit && error.isTransient)
        #expect(!error.description.contains(secret))
        let offline = Subprocess.Output(
            status: 1, stdout: Data(), stderr: Data("offline\n\(secret)\nconnection refused".utf8))
        #expect(LLMError.isUnreachable(LLMBackend.codexFailure(offline, input: secret)))
    }

    @Test("An API-key login receives no input and blocks exec even though it exits successfully")
    func rejectedLoginStopsBeforeExec() async throws {
        let home = Home.sandbox()
        defer { try? FileManager.default.removeItem(at: home.url) }
        let tool = home.url.appendingPathComponent("fake-codex")
        let script = """
        #!/bin/sh
        case "$*" in
          *"login status")
            cat > "$HOME/login-input"
            echo 'Logged in using an API key - sk-example' >&2
            exit 0 ;;
        esac
        touch "$HOME/called-exec"
        exit 1
        """
        try script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let model = LLMBackend.codexCLI(path: tool.path, model: nil, effort: nil)
        do {
            _ = try await Home.$scoped.withValue(home) {
                try await model.call("Summarize", "Private meeting")
            }
            Issue.record("An API key must never be accepted.")
        } catch {
            #expect(LLMError.isSignedOut(error))
            #expect(!String(describing: error).contains("sk-example"))
        }
        let login = try Data(contentsOf: home.url.appendingPathComponent("login-input"))
        #expect(login.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: home.url.appendingPathComponent("called-exec").path))
    }

    @Test("A ChatGPT login enables stdin-only submission and cleanup after reading the final file")
    func validLoginAllowsExec() async throws {
        let home = Home.sandbox()
        defer { try? FileManager.default.removeItem(at: home.url) }
        let tool = home.url.appendingPathComponent("fake-codex")
        let script = """
        #!/bin/sh
        case "$*" in
          *"login status") echo 'Logged in using ChatGPT' >&2; exit 0 ;;
          *"Private meeting"*) exit 12 ;;
        esac
        test "$1" = exec || exit 13
        while [ "$#" -gt 1 ]; do
          if [ "$1" = --output-last-message ]; then
            printf '%s' "$2" > "$HOME/answer-path"
            cat > "$2"
            exit 0
          fi
          shift
        done
        exit 14
        """
        try script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let model = LLMBackend.codexCLI(path: tool.path, model: nil, effort: nil)
        let output = try await Home.$scoped.withValue(home) {
            try await model.call("Summarize", "Private meeting")
        }
        #expect(output == "Summarize\n\nPrivate meeting")
        let path = try String(contentsOf: home.url.appendingPathComponent("answer-path"), encoding: .utf8)
        #expect(!FileManager.default.fileExists(atPath: path))
    }
}
