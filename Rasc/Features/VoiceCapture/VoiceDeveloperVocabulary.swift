import Foundation
import RascCore

/// Built-in programming terms for Voice to Scratchpad and Dictate.
///
/// They go through the same `VoiceGlossary` as Custom Words, after filler removal.
/// There is no model, no network, and the transcript is not logged. The list is not
/// stored and does not appear in Settings.
///
/// Off until recall is measured on real speech in Portuguese, English, and Spanish.
/// No aliases: a heard-as spelling is included only when a transcript cites it, and
/// none of these terms has one. A wrong alias inserts the term by itself.
/// Terms that rewrite an ordinary word were left out ("end point", "producto",
/// "quiero", "clon", "crudo", "paginación").
enum VoiceDeveloperVocabulary {
    /// Flip only after the false-insertion set stays clean and Parakeet recall is measured.
    static let isEnabled = false

    /// Usual written forms. About 150 terms a person would dictate in a prompt.
    static let terms: [String] = [
        // Git and review
        "PR", "pull request", "merge request", "merge", "branch", "commit", "rebase",
        "Git", "GitHub", "GitLab", "Bitbucket",
        "checkout", "fork", "fetch", "push", "pull", "stash", "tag",
        "remote", "upstream", "diff", "patch", "squash", "submodule", "worktree",
        "blame", "amend", "main", "HEAD",
        // Shipping
        "deploy", "staging", "release", "feature flag", "environment", "build",
        "pipeline", "artifact", "semver", ".gitignore",
        // Infra
        "Docker", "Dockerfile", "Kubernetes", "Terraform", "Ansible", "Nginx", "Jenkins", "Helm",
        "AWS", "GCP", "Azure", "Cloudflare", "Vercel", "Netlify", "Heroku", "Lambda",
        "S3", "DNS", "CDN", "TLS", "SSH", "HTTP", "HTTPS", "CI",
        "container", "cluster", "pod",
        // Data and API
        "API", "REST", "GraphQL", "gRPC", "JSON", "YAML", "XML", "CSV", "SQL",
        "PostgreSQL", "MySQL", "SQLite", "Redis", "MongoDB", "Supabase", "Prisma",
        "schema", "Alembic", "index", "queue", "Kafka", "payload",
        "JWT", "OAuth", "CORS", "SDK", "CLI", "URL",
        // Languages and tools
        "TypeScript", "JavaScript", "Python", "Swift", "SwiftUI", "Kotlin", "Rust", "Go", "Java",
        "React", "Next.js", "Node.js", "npm", "pnpm",
        "Django", "Flask", "FastAPI", "Rails", "Spring", "Pydantic", "Tailwind",
        "Vite", "ESLint", "Prettier", "pytest", "Playwright", "Xcode",
        "regex", "async", "await", "monorepo", "refactor", "lint", "boolean", "enum",
        "stdout", "stderr", "ILIKE", "GRDB", "AppKit",
        "localhost", "middleware", "breakpoint", "linter", "callback", "deadlock",
        "replica", "stdin", "UUID", "protobuf", "cron",
        "Cargo", "Jest", "Cypress", "Sentry", "Cocoa",
    ]

    /// User terms first. A user term with the same letters replaces the built-in spelling.
    /// When `enabled` is false, only `userWords` are returned.
    static func merged(with userWords: [VoiceCustomWord], enabled: Bool = isEnabled) -> [VoiceCustomWord] {
        guard enabled else { return userWords }
        let claimed = Set(userWords.map { VoiceGlossary.letters($0.term) })
        let builtIn = terms.compactMap { term -> VoiceCustomWord? in
            let key = VoiceGlossary.letters(term)
            guard !key.isEmpty, !claimed.contains(key) else { return nil }
            return VoiceCustomWord(
                id: identifier(for: term),
                term: term,
                alias: nil,
                createdAt: Date(timeIntervalSince1970: 0)
            )
        }
        return userWords + builtIn
    }

    /// Stable for tests. Not stored.
    private static func identifier(for term: String) -> UUID {
        var bytes = [UInt8](repeating: 0xA5, count: 16)
        for (offset, byte) in term.utf8.enumerated() {
            bytes[offset % 16] &+= byte
            bytes[(offset &* 3) % 16] ^= byte
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
