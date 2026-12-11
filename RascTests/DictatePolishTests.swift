import AppKit
import Foundation
import Testing
@testable import Rasc
@testable import RascCore

@Suite
struct DictatePolishTests {
    private struct CommandFixture: Decodable {
        let id: String
        let language: String
        let category: [String]
        let input: String
        let destination: String
        let expected: String
    }

    private struct GuardFixture: Decodable {
        let id: String
        let language: String
        let category: [String]
        let source: String
        let proposal: String
        let accept: Bool
    }

    @Test func commandFixturesCoverEnglishAndPortuguese() throws {
        let cases = try load(CommandFixture.self, name: "DictatePolish.v1.jsonl")
        #expect(Set(cases.map(\.id)).count == cases.count)
        #expect(cases.filter { $0.language == "en" }.count >= 8)
        #expect(cases.filter { $0.language == "pt" }.count >= 8)
        for fixture in cases {
            let destination = try destination(fixture.destination, id: fixture.id)
            let output = DictatePolish.commandText(transcript: fixture.input, destination: destination)
            #expect(output == fixture.expected, "\(fixture.id)")
        }
    }

    @Test func guardFixturesRejectDroppedNamesNumbersDatesAndIdentifiers() throws {
        let cases = try load(GuardFixture.self, name: "DictatePolishGuards.v1.jsonl")
        #expect(cases.contains { $0.language == "en" })
        #expect(cases.contains { $0.language == "pt" })
        for fixture in cases {
            let accepted = DictatePolishGuards.acceptedText(source: fixture.source, proposal: fixture.proposal)
            if fixture.accept {
                #expect(accepted != nil, "\(fixture.id)")
            } else {
                #expect(accepted == nil, "\(fixture.id)")
            }
        }
    }

    @Test func onlyKnownCursorAndJetBrainsEditorsAreVerbatim() {
        #expect(DictatePolishTarget.destination(bundleIdentifier: "com.todesktop.230313mzl4w4u92", appName: nil) == .verbatim)
        #expect(DictatePolishTarget.destination(bundleIdentifier: "com.todesktop.other", appName: nil) == .standard)
        #expect(DictatePolishTarget.destination(bundleIdentifier: "com.jetbrains.intellij", appName: nil) == .verbatim)
        #expect(DictatePolishTarget.destination(bundleIdentifier: "com.jetbrains.toolbox", appName: nil) == .standard)
    }

    @Test func spokenCommandsFireOnlyAsAWholePhrase() {
        #expect(DictateSpokenCommands.apply("adicione uma nova linha no arquivo") == "adicione uma nova linha no arquivo")
        #expect(DictateSpokenCommands.apply("apaga isso do código e refaz") == "apaga isso do código e refaz")
        #expect(DictateSpokenCommands.apply("Deixa o parser. apaga isso do código e refaz") == "Deixa o parser. apaga isso do código e refaz")
        #expect(DictateSpokenCommands.apply("add a new line in the file") == "add a new line in the file")
        #expect(DictateSpokenCommands.apply("open the file new line") == "open the file new line")
        #expect(DictateSpokenCommands.apply("Leave the helper. scratch that out of the code and rewrite it") == "Leave the helper. scratch that out of the code and rewrite it")
        #expect(DictateSpokenCommands.apply("scratch that from the diff and redo the test") == "scratch that from the diff and redo the test")
        #expect(DictateSpokenCommands.apply("keep the comment \"wait ... nova linha\" in the file") == "keep the comment \"wait ... nova linha\" in the file")

        #expect(DictateSpokenCommands.apply("nova linha") == "\n")
        #expect(DictateSpokenCommands.apply("new line") == "\n")
        #expect(DictateSpokenCommands.apply("abre o arquivo. nova linha") == "abre o arquivo.\n")
        #expect(DictateSpokenCommands.apply("abre o arquivo. nova linha.") == "abre o arquivo.\n")
        #expect(DictateSpokenCommands.apply("open the file. new line") == "open the file.\n")
        #expect(DictateSpokenCommands.apply("abre o arquivo ... nova linha") == "abre o arquivo\n")
        #expect(DictateSpokenCommands.apply("open the file ... new line") == "open the file\n")
        #expect(DictateSpokenCommands.apply("abre o arquivo … nova linha") == "abre o arquivo\n")
        #expect(DictateSpokenCommands.apply("abre o arquivo. nova linha agora") == "abre o arquivo. nova linha agora")

        #expect(DictateSpokenCommands.apply(
            "abre o arquivo nova linha",
            spoken: "abre o arquivo ... nova linha"
        ) == "abre o arquivo\n")
        #expect(DictateSpokenCommands.apply(
            "check Pydantic nova linha",
            spoken: "check Pyndanic ... nova linha"
        ) == "check Pydantic\n")
        #expect(DictateSpokenCommands.apply(
            "use Datadog nova linha",
            spoken: "use data dog ... nova linha"
        ) == "use Datadog\n")
        #expect(DictateSpokenCommands.apply(
            "check Pydantic nova linha",
            spoken: "check ... Pyndanic nova linha"
        ) == "check Pydantic nova linha")
        #expect(DictateSpokenCommands.apply(
            "use Datadog nova linha",
            spoken: "use data ... dog nova linha"
        ) == "use Datadog nova linha")
        #expect(DictateSpokenCommands.apply(
            "open the file new line",
            spoken: "open the file … new line"
        ) == "open the file\n")
        #expect(DictateSpokenCommands.apply(
            "abre o arquivo nova linha",
            spoken: "abre o arquivo ... uh nova linha"
        ) == "abre o arquivo\n")
        #expect(DictateSpokenCommands.apply(
            "adicione uma nova linha no arquivo",
            spoken: "adicione uma nova linha no arquivo"
        ) == "adicione uma nova linha no arquivo")
        #expect(DictatePolish.commandText(
            transcript: "Deixa o parser. apaga isso do código e refaz",
            destination: .standard,
            spoken: "Deixa o parser ... apaga isso do código e refaz"
        ) == "Deixa o parser. apaga isso do código e refaz")

        #expect(DictateSpokenCommands.apply("refatora o parser ... nova linha ... cobre o caso vazio") == "refatora o parser\ncobre o caso vazio")
        #expect(DictateSpokenCommands.apply("refactor the parser ... new line ... cover the empty case") == "refactor the parser\ncover the empty case")
        #expect(DictateSpokenCommands.apply("escreve o teste. nova linha. chama o helper") == "escreve o teste.\nchama o helper")
        #expect(DictateSpokenCommands.apply("write the test. new line. call the helper") == "write the test.\ncall the helper")
        #expect(DictateSpokenCommands.apply("mantém o guard ... apaga isso ... e segue") == "e segue")
        #expect(DictateSpokenCommands.apply("keep the guard ... scratch that ... and continue") == "and continue")
        #expect(DictateSpokenCommands.apply(
            "refactor the parser new line cover the empty case",
            spoken: "refactor the parser ... new line ... cover the empty case"
        ) == "refactor the parser\ncover the empty case")
    }

    @Test func customWordRewritesKeepThePauseOnTheNextCommand() {
        #expect(DictateSpokenCommands.apply(
            "use Datadog nova linha check data",
            spoken: "use data dog ... nova linha ... check data"
        ) == "use Datadog\ncheck data")
        #expect(DictateSpokenCommands.apply(
            "use Datadog nova linha walk the dog",
            spoken: "use data dog ... nova linha ... walk the dog"
        ) == "use Datadog\nwalk the dog")
        #expect(DictateSpokenCommands.apply(
            "fix foobar nova linha check bar",
            spoken: "fix foo<unk>bar ... nova linha ... check bar"
        ) == "fix foobar\ncheck bar")
        #expect(DictateSpokenCommands.apply(
            "use Datadog and a b c d e data nova linha",
            spoken: "use data dog and a b c d e data ... nova linha"
        ) == "use Datadog and a b c d e data\n")
        #expect(DictateSpokenCommands.apply(
            "use VS Code nova linha",
            spoken: "use vscode ... uh nova linha"
        ) == "use VS Code\n")
        #expect(DictateSpokenCommands.apply(
            "use Datadog nova linha",
            spoken: "use data ... uh dog nova linha"
        ) == "use Datadog nova linha")
        #expect(DictateSpokenCommands.apply(
            "abre um carro nova linha",
            spoken: "abre um carro ... nova linha"
        ) == "abre um carro\n")
        #expect(DictateSpokenCommands.apply(
            "hello um nova linha",
            spoken: "hello ... um nova linha"
        ) == "hello um nova linha")
        #expect(DictateSpokenCommands.apply(
            "hello um nova linha",
            spoken: "hello ... uh um nova linha"
        ) == "hello um nova linha")
        #expect(DictateSpokenCommands.apply(
            "hello, um nova linha",
            spoken: "hello, um ... um nova linha"
        ) == "hello, um nova linha")
        #expect(DictateSpokenCommands.apply(
            "use Datadog um nova linha",
            spoken: "use data dog ... um nova linha"
        ) == "use Datadog um nova linha")
        #expect(DictateSpokenCommands.apply(
            "use Datadog há nova linha",
            spoken: "use data dog ... há nova linha"
        ) == "use Datadog há nova linha")
        #expect(DictateSpokenCommands.apply(
            "use Datadog oh new line",
            spoken: "use data dog ... oh new line"
        ) == "use Datadog oh new line")
        #expect(DictateSpokenCommands.apply(
            "use NewRelic new line",
            spoken: "use new relic ... new line"
        ) == "use NewRelic\n")
        #expect(DictateSpokenCommands.apply(
            "open Scratchpad scratch that",
            spoken: "open scratch pad ... scratch that"
        ) == "")
        #expect(DictateSpokenCommands.apply(
            "use NovaEra nova linha",
            spoken: "use nova era ... nova linha"
        ) == "use NovaEra\n")
        #expect(DictateSpokenCommands.apply(
            "use Datadog data nova linha",
            spoken: "use data dog data ... uh nova linha"
        ) == "use Datadog data\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello <unk> ... uh nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply(
            "check Pydantic Datadog nova linha",
            spoken: "check Pyndanic data dog ... nova linha"
        ) == "check Pydantic Datadog\n")
        #expect(DictateSpokenCommands.apply(
            "use Pydantic VS Code nova linha",
            spoken: "use Pyndanic vscode ... uh nova linha"
        ) == "use Pydantic VS Code\n")
        #expect(DictateSpokenCommands.apply(
            "use Datadog scratch that",
            spoken: "use data dog ... scratch that"
        ) == "")
        #expect(DictateSpokenCommands.apply(
            "use Datadog nova linha",
            spoken: "use ... data dog ... nova linha"
        ) == "use Datadog\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello ... uh um, nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello ... [silence] um, nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello ... [blank_audio] hm, nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello ... <unk> eh, nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello ... (silence) hã, nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello ... <|nospeech|> nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello ... <|en|> nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply(
            "hello nova linha",
            spoken: "hello ... <|0.00|> nova linha"
        ) == "hello\n")
        #expect(DictateSpokenCommands.apply("use uh/nova linha") == "use uh/nova linha")
        #expect(DictateSpokenCommands.apply(
            "use uh/nova linha",
            spoken: "use ... uh/nova linha"
        ) == "use uh/nova linha")
        #expect(DictateSpokenCommands.apply(
            "use uh@nova linha",
            spoken: "use ... uh@nova linha"
        ) == "use uh@nova linha")
        #expect(DictateSpokenCommands.apply(
            "use uh/scratch that",
            spoken: "use ... uh/scratch that"
        ) == "use uh/scratch that")
        #expect(DictateSpokenCommands.apply(
            "he said 'wait ... new line ... ok'"
        ) == "he said 'wait ... new line ... ok'")
        #expect(DictateSpokenCommands.apply(
            "he said 'wait ... new line ... ok'",
            spoken: "he said 'wait ... new line ... ok'"
        ) == "he said 'wait ... new line ... ok'")
        #expect(DictateSpokenCommands.apply(
            "he said ‘wait ... new line ... ok’"
        ) == "he said ‘wait ... new line ... ok’")
        #expect(DictateSpokenCommands.apply(
            "open /nova linha",
            spoken: "open ... /nova linha"
        ) == "open /nova linha")
        #expect(DictateSpokenCommands.apply(
            "open \"nova linha, ok\"",
            spoken: "open ... \"nova linha, ok\""
        ) == "open \"nova linha, ok\"")
        #expect(DictateSpokenCommands.apply(
            "open (nova linha, ok)",
            spoken: "open ... (nova linha, ok)"
        ) == "open (nova linha, ok)")
        #expect(DictateSpokenCommands.apply(
            "open -nova linha",
            spoken: "open ... -nova linha"
        ) == "open -nova linha")
        #expect(DictateSpokenCommands.apply(
            "tag #nova linha",
            spoken: "tag ... #nova linha"
        ) == "tag #nova linha")
        #expect(DictateSpokenCommands.apply(
            "cost $nova linha",
            spoken: "cost ... $nova linha"
        ) == "cost $nova linha")
        #expect(DictateSpokenCommands.apply(
            "if x < y | z nova linha",
            spoken: "if x < y | z ... nova linha"
        ) == "if x < y | z\n")
        #expect(DictateSpokenCommands.apply(
            "hello (a | b nova linha",
            spoken: "hello (a | b ... nova linha"
        ) == "hello (a | b\n")
        #expect(DictateSpokenCommands.apply(
            "hello [a | b nova linha",
            spoken: "hello [a | b ... nova linha"
        ) == "hello [a | b\n")
        #expect(DictateSpokenCommands.apply(
            "open ... /nova linha",
            spoken: "open ... <unk> /nova linha"
        ) == "open ... /nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (nova linha, ok)",
            spoken: "open ... [silence] (nova linha, ok)"
        ) == "open ... (nova linha, ok)")
        #expect(DictateSpokenCommands.apply(
            "open .../nova linha",
            spoken: "open ... uh /nova linha"
        ) == "open .../nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (nova linha, ok)",
            spoken: "open ... uh, (nova linha, ok)"
        ) == "open ... (nova linha, ok)")
        #expect(DictateSpokenCommands.apply(
            "open ... \"nova linha, ok\"",
            spoken: "open ... <unk> \"nova linha, ok\""
        ) == "open ... \"nova linha, ok\"")
        #expect(DictateSpokenCommands.apply(
            "open ... -nova linha",
            spoken: "open ... [silence] -nova linha"
        ) == "open ... -nova linha")
        #expect(DictateSpokenCommands.apply(
            "tag ... #nova linha",
            spoken: "tag ... [silence] #nova linha"
        ) == "tag ... #nova linha")
        #expect(DictateSpokenCommands.apply(
            "cost ... $nova linha",
            spoken: "cost ... [silence] $nova linha"
        ) == "cost ... $nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... /nova linha",
            spoken: "open ... /<unk>nova linha"
        ) == "open ... /nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... ( nova linha, ok)",
            spoken: "open ... (<unk> nova linha, ok)"
        ) == "open ... ( nova linha, ok)")
        #expect(DictateSpokenCommands.apply(
            "a ... (| b) nova linha",
            spoken: "a ... (| b) nova linha"
        ) == "a ... (| b) nova linha")
        #expect(DictateSpokenCommands.apply(
            "hello (test) nova linha",
            spoken: "hello (test) ... nova linha"
        ) == "hello (test)\n")
        #expect(DictateSpokenCommands.apply(
            "he said \"hi\" nova linha",
            spoken: "he said \"hi\" ... nova linha"
        ) == "he said \"hi\"\n")
        #expect(DictateSpokenCommands.apply(
            "he said 'hi' nova linha",
            spoken: "he said 'hi' ... nova linha"
        ) == "he said 'hi'\n")
        #expect(DictateSpokenCommands.apply(
            "done [v1] nova linha",
            spoken: "done [v1] ... nova linha"
        ) == "done [v1]\n")
        #expect(DictateSpokenCommands.apply(
            "50% nova linha",
            spoken: "50% ... nova linha"
        ) == "50%\n")
        #expect(DictateSpokenCommands.apply(
            "if x < (y | z) nova linha",
            spoken: "if x < (y | z) ... nova linha"
        ) == "if x < (y | z)\n")
        #expect(DictateSpokenCommands.apply(
            "open (a) nova linha",
            spoken: "open (a) ... <unk> nova linha"
        ) == "open (a)\n")
        #expect(DictateSpokenCommands.apply(
            "if x ... < y nova linha",
            spoken: "if x ... < y ... nova linha"
        ) == "if x < y\n")
        #expect(DictateSpokenCommands.apply(
            "if x ... < y then z nova linha",
            spoken: "if x ... < y then z ... nova linha"
        ) == "if x < y then z\n")
        #expect(DictateSpokenCommands.apply(
            "open ... (a nova linha",
            spoken: "open ... (a ... nova linha"
        ) == "open (a\n")
        #expect(DictateSpokenCommands.apply(
            "open ... ((a)) nova linha",
            spoken: "open ... <unk> ((a)) nova linha"
        ) == "open ... ((a)) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... [(a)] nova linha",
            spoken: "open ... <unk> [(a)] nova linha"
        ) == "open ... [(a)] nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (<a>) nova linha",
            spoken: "open ... <unk> (<a>) nova linha"
        ) == "open ... (<a>) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open (a ... ) nova linha",
            spoken: "open (a ... ) <unk> nova linha"
        ) == "open (a ... ) nova linha")
        #expect(DictateSpokenCommands.apply(
            "if x ... > nova linha",
            spoken: "if x ... > <unk> nova linha"
        ) == "if x ... > nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... () nova linha",
            spoken: "open ... (uh) nova linha"
        ) == "open ... () nova linha")
        #expect(DictateSpokenCommands.apply(
            "if x <| a nova linha",
            spoken: "if x <| a ... nova linha"
        ) == "if x <| a\n")
        #expect(DictateSpokenCommands.apply(
            "if x < | a nova linha",
            spoken: "if x < | a ... nova linha"
        ) == "if x < | a\n")
        #expect(DictateSpokenCommands.apply(
            "open ... <| a ) nova linha",
            spoken: "open ... <| a ) uh nova linha"
        ) == "open ... <| a ) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open (silence ... ) nova linha",
            spoken: "open (silence ... ) <unk> nova linha"
        ) == "open (silence ... ) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open (silence ... ) nova linha",
            spoken: "open (silence ... ) uh nova linha"
        ) == "open (silence ... ) nova linha")
        #expect(DictateSpokenCommands.apply(
            "if x <unk ... > nova linha",
            spoken: "if x <unk ... > uh nova linha"
        ) == "if x <unk ... > nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (unk) nova linha",
            spoken: "open ... (unk) uh nova linha"
        ) == "open ... (unk) nova linha")
        #expect(DictateSpokenCommands.apply(
            "she said \"wait ... here\nhello nova linha",
            spoken: "she said \"wait ... here\nhello ... nova linha"
        ) == "she said \"wait ... here\nhello\n")
        #expect(DictateSpokenCommands.apply(
            "open ... <| a > nova linha",
            spoken: "open ... <| a > uh nova linha"
        ) == "open ... <| a > nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <| a > nova linha",
            spoken: "uh open ... <| a > nova linha"
        ) == "open ... <| a > nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... < | a |> nova linha",
            spoken: "open ... < | a |> uh nova linha"
        ) == "open ... < | a |> nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (silence > nova linha",
            spoken: "open ... (silence > uh nova linha"
        ) == "open ... (silence > nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <unk ) nova linha",
            spoken: "open ... <unk ) uh nova linha"
        ) == "open ... <unk ) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... (silence <unk>) nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open ... (silence >) nova linha",
            spoken: "open ... (silence >) uh nova linha"
        ) == "open ... (silence >) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (silence /) nova linha",
            spoken: "open ... (silence /) uh nova linha"
        ) == "open ... (silence /) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (silence,) nova linha",
            spoken: "open ... (silence,) uh nova linha"
        ) == "open ... (silence,) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (\"silence\") nova linha",
            spoken: "open ... (\"silence\") uh nova linha"
        ) == "open ... (\"silence\") nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (silence ) nova linha",
            spoken: "open ... (silence (silence)) nova linha"
        ) == "open ... (silence ) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <| a + b |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <| -1 |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <| <unk> |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <|   |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open ... (silence silence) nova linha",
            spoken: "open ... (silence silence) uh nova linha"
        ) == "open ... (silence silence) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... [silence unk] nova linha",
            spoken: "open ... [silence unk] uh nova linha"
        ) == "open ... [silence unk] nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... [blank_audio unk] nova linha",
            spoken: "open ... [blank_audio unk] uh nova linha"
        ) == "open ... [blank_audio unk] nova linha")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open <| a ... b |> nova linha"
        ) == "open nova linha")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open <| a ... uh |> nova linha"
        ) == "open nova linha")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <| ... |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <| (a) |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <| (silence) |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <| [silence] |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open nova linha",
            spoken: "open ... <| ( |> nova linha"
        ) == "open\n")
        #expect(DictateSpokenCommands.apply(
            "open hello nova linha",
            spoken: "open <| \" |> hello ... nova linha"
        ) == "open hello\n")
        #expect(DictateSpokenCommands.apply(
            "open ... (silence >) nova linha",
            spoken: "open ... (silence >) uh nova linha"
        ) == "open ... (silence >) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... [silence ] nova linha",
            spoken: "open ... [silence [silence]] nova linha"
        ) == "open ... [silence ] nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... [blank_audio ] nova linha",
            spoken: "open ... [blank_audio [blank_audio]] nova linha"
        ) == "open ... [blank_audio ] nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... [unk ] nova linha",
            spoken: "open ... [unk [unk]] nova linha"
        ) == "open ... [unk ] nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <unk > nova linha",
            spoken: "open ... <unk <unk>> nova linha"
        ) == "open ... <unk > nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <||> nova linha",
            spoken: "open ... <||> uh nova linha"
        ) == "open ... <||> nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <||> nova linha",
            spoken: "open ... <|<unk>|> uh nova linha"
        ) == "open ... <||> nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... (sílence) nova linha",
            spoken: "open ... (sílence) uh nova linha"
        ) == "open ... (sílence) nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... [sílence] nova linha",
            spoken: "open ... [sílence] uh nova linha"
        ) == "open ... [sílence] nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <| a c |> nova linha",
            spoken: "open ... <| a <| b |> c |> nova linha"
        ) == "open ... <| a c |> nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <|b|> nova linha",
            spoken: "open ... <|<|a|>b|> nova linha"
        ) == "open ... <|b|> nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <| a |> nova linha",
            spoken: "open ... <[silence]| a |> nova linha"
        ) == "open ... <| a |> nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <| a |> nova linha",
            spoken: "open ... <| a |[blank_audio]> nova linha"
        ) == "open ... <| a |> nova linha")
        #expect(DictateSpokenCommands.apply(
            "open ... <||> nova linha",
            spoken: "open ... <||> uh nova linha"
        ) == "open ... <||> nova linha")
        #expect(DictateSpokenCommands.apply(
            "open \"hello \" nova linha",
            spoken: "open \"hello (silence\n) \" ... nova linha"
        ) == "open \"hello \"\n")
    }

    @Test func scratchThatStaysInsideTheCurrentDictation() {
        let olderNote = "Secret older note about project 88."
        let dictation = "Keep the note from yesterday. Move it to Monday ... scratch that ... to Friday."
        let output = DictateSpokenCommands.apply(dictation)
        #expect(output == "Keep the note from yesterday. to Friday.")
        #expect(!output.contains("Monday"))
        #expect(!output.contains("Secret"))
        #expect(!output.contains("88"))
        #expect(olderNote != dictation)
    }

    @Test func commandsKeepTheOriginalSpacingAroundSymbolsAndPunctuation() {
        #expect(DictateSpokenCommands.apply("He said \"hi\". New line. Ok.") == "He said \"hi\".\nOk.")
        #expect(DictateSpokenCommands.apply("We sold 1,000 units. New line. Next.") == "We sold 1,000 units.\nNext.")
        #expect(DictateSpokenCommands.apply("Pi is 3.14. New line. Next.") == "Pi is 3.14.\nNext.")
        #expect(DictateSpokenCommands.apply("run swift test --filter Foo, new line, then") == "run swift test --filter Foo\nthen")
        #expect(DictateSpokenCommands.apply("the file (main.swift). New line. Ok") == "the file (main.swift).\nOk")
        #expect(DictateSpokenCommands.apply("R & D. New line. Ok") == "R & D.\nOk")
        #expect(DictateSpokenCommands.apply("PR #12. New line. Ok") == "PR #12.\nOk")
        #expect(DictateSpokenCommands.apply("wait — no. New line. Ok") == "wait — no.\nOk")
        #expect(DictateSpokenCommands.apply("Ele disse \"oi\". Nova linha. Certo.") == "Ele disse \"oi\".\nCerto.")
        #expect(DictateSpokenCommands.apply("Vendemos 1,000 itens. Nova linha. Próximo.") == "Vendemos 1,000 itens.\nPróximo.")
        for text in [
            "He said \"hi\". Ok.", "We sold 1,000 units.", "run swift test --filter Foo", "the file (main.swift)",
            "R & D", "PR #12", "wait — no", "Ele disse \"oi\".",
        ] {
            #expect(DictateSpokenCommands.apply(text) == text)
        }
    }

    @Test func listMarkersInsideASentenceAreNotLists() {
        for text in [
            "fix issue number 12 and issue number 13",
            "ranked number one in sales and number two in support",
            "o número um e o número dois",
            "corrige o issue número 12 e o issue número 13",
        ] {
            #expect(DictateSpokenCommands.apply(text) == text)
        }
        #expect(DictateSpokenCommands.apply("buy ... number one milk ... number two eggs") == "buy\n1. milk\n2. eggs")
        #expect(DictateSpokenCommands.apply("compras. número um leite. número dois ovos") == "compras.\n1. leite.\n2. ovos")
    }

    @Test func scratchNeedsASpokenPauseOrTheStartOfTheDictation() {
        for text in [
            "O log antigo está ocupando espaço. Apaga isso.",
            "Viu o arquivo? Apaga isso, por favor.",
            "The old log is taking space. Scratch that.",
            "Did you see the file? Scratch that, please.",
        ] {
            #expect(DictateSpokenCommands.apply(text) == text)
        }
        #expect(DictateSpokenCommands.apply(
            "O log antigo está ocupando espaço. Apaga isso.",
            spoken: "O log antigo está ocupando espaço. Apaga isso."
        ) == "O log antigo está ocupando espaço. Apaga isso.")
        #expect(DictateSpokenCommands.apply("comprar pão ... apaga isso ... comprar leite") == "comprar leite")
        #expect(DictateSpokenCommands.apply("buy bread ... scratch that ... buy milk") == "buy milk")
        #expect(DictateSpokenCommands.apply(
            "Comprar pão. Apaga isso. Comprar leite",
            spoken: "Comprar pão ... Apaga isso ... Comprar leite"
        ) == "Comprar leite")
    }

    @Test func portugueseScratchThatKeepsTheEarlierSentence() {
        let output = DictateSpokenCommands.apply("Guarda a nota de ontem. Move para segunda ... apaga isso ... para sexta.")
        #expect(output == "Guarda a nota de ontem. para sexta.")
        #expect(!output.contains("segunda"))
    }

    @Test(arguments: [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "com.github.wez.wezterm",
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",
        "com.jetbrains.intellij",
        "com.sublimetext.4",
        "dev.zed.Zed",
    ])
    func terminalAndEditorReceiveTheRawTranscript(bundle: String) async {
        let input = "buy milk new line buy bread"
        let destination = DictatePolishTarget.destination(bundleIdentifier: bundle, appName: nil)
        #expect(destination == .verbatim)
        let output = await DictatePolish.insertionText(
            transcript: input,
            destination: destination,
            client: clientThatMustNotRun()
        )
        #expect(output == input)
    }

    @Test(arguments: ["com.apple.mail", "com.microsoft.Outlook", "org.mozilla.thunderbird"])
    func mailReceivesParagraphs(bundle: String) async {
        #expect(DictatePolishTarget.destination(bundleIdentifier: bundle, appName: "Ignored") == .paragraphs)
        let output = await DictatePolish.insertionText(
            transcript: "Hi Ana. Please review.",
            destination: .paragraphs,
            client: clientThatMustNotRun()
        )
        #expect(output == "Hi Ana.\n\nPlease review.")
    }

    @Test func otherAppsGetCommandsWithoutAChatStyle() async {
        #expect(DictatePolishTarget.destination(bundleIdentifier: "com.apple.Safari", appName: "Safari") == .standard)
        #expect(DictatePolishTarget.destination(bundleIdentifier: "com.apple.Notes", appName: "Notes") == .standard)
        #expect(DictatePolishTarget.destination(bundleIdentifier: nil, appName: "TextEdit") == .standard)
        #expect(DictatePolishTarget.destination(bundleIdentifier: nil, appName: "Terminal") == .verbatim)
        #expect(DictatePolishTarget.destination(bundleIdentifier: nil, appName: "Mail") == .paragraphs)
        let output = DictatePolish.commandText(
            transcript: "Ship it. Thanks.",
            destination: .standard
        )
        #expect(output == "Ship it. Thanks.")
    }

    @Test func modelTimeoutFallsBackToCommandText() async {
        let source = "Ship build 42 today"
        let client = DictatePolishClient(
            isAvailable: { true },
            cleanup: { _ in
                try await Task.sleep(for: .seconds(30))
                return "Ship the build today"
            }
        )
        let start = ContinuousClock.now
        let output = await DictatePolish.insertionText(
            transcript: source,
            destination: .standard,
            client: client,
            timeout: DictatePolish.modelTimeout
        )
        #expect(output == source)
        #expect(DictatePolish.modelTimeout == .milliseconds(1500))
        #expect(start.duration(to: .now) < .seconds(3))
    }

    @Test func unavailableModelDoesNotRunCleanup() async {
        let client = DictatePolishClient(
            isAvailable: { false },
            cleanup: { _ in
                try await Task.sleep(for: .seconds(30))
                return "nope"
            }
        )
        let start = ContinuousClock.now
        let output = await DictatePolish.insertionText(
            transcript: "buy milk ... new line ... buy bread",
            destination: .standard,
            client: client
        )
        #expect(output == "buy milk\nbuy bread")
        #expect(start.duration(to: .now) < .milliseconds(500))
    }

    @Test func failingModelFallsBackToCommandText() async {
        struct Boom: Error {}
        let client = DictatePolishClient(
            isAvailable: { true },
            cleanup: { _ in throw Boom() }
        )
        let output = await DictatePolish.insertionText(
            transcript: "buy milk ... new line ... buy bread",
            destination: .standard,
            client: client
        )
        #expect(output == "buy milk\nbuy bread")
    }

    @Test func modelThatDropsANumberOrNameFallsBack() async {
        let numberClient = DictatePolishClient(
            isAvailable: { true },
            cleanup: { _ in "Ship the build today and the notes" }
        )
        let numberOutput = await DictatePolish.insertionText(
            transcript: "Ship build 42 today ... new line ... and the notes",
            destination: .standard,
            client: numberClient
        )
        #expect(numberOutput == "Ship build 42 today\nand the notes")

        let nameClient = DictatePolishClient(
            isAvailable: { true },
            cleanup: { _ in "Meet about the build" }
        )
        let nameOutput = await DictatePolish.insertionText(
            transcript: "Meet Ana about the build",
            destination: .standard,
            client: nameClient
        )
        #expect(nameOutput == "Meet Ana about the build")
    }

    @Test func acceptedCleanupReplacesRepetition() async {
        let client = DictatePolishClient(
            isAvailable: { true },
            cleanup: { text in
                try await Task.sleep(for: .milliseconds(40))
                return text.replacingOccurrences(of: "it it", with: "it")
            }
        )
        let output = await DictatePolish.insertionText(
            transcript: "I think we should ship it it",
            destination: .standard,
            client: client,
            timeout: .milliseconds(1500)
        )
        #expect(output == "I think we should ship it")
    }

    private func clientThatMustNotRun() -> DictatePolishClient {
        DictatePolishClient(
            isAvailable: { true },
            cleanup: { _ in "should-not-run" }
        )
    }

    private func destination(_ raw: String, id: String) throws -> DictatePolishDestination {
        switch raw {
        case "verbatim": .verbatim
        case "paragraphs": .paragraphs
        case "standard": .standard
        default: throw FixtureError.unknownDestination(id)
        }
    }

    private func load<T: Decodable>(_ type: T.Type, name: String) throws -> [T] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(name)")
        let text = try String(contentsOf: url, encoding: .utf8)
        let decoder = JSONDecoder()
        var decoded: [T] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            decoded.append(try decoder.decode(T.self, from: Data(trimmed.utf8)))
        }
        return decoded
    }

    private enum FixtureError: Error {
        case unknownDestination(String)
    }
}

@MainActor
@Suite
struct DictatePolishSettingTests {
    @Test func polishDefaultsOffAndPersists() {
        let suiteName = "DictatePolishSettingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let capture = VoiceCapture(
            preferences: defaults,
            supported: true,
            presentWindows: false,
            speech: .init(
                assetsAvailable: { false },
                prepare: {},
                transcribe: { _, _ in "" },
                release: {}
            ),
            pasteboard: pasteboard
        )
        #expect(!capture.dictatePolish)
        capture.setDictatePolish(true)
        #expect(capture.dictatePolish)
        #expect(defaults.bool(forKey: VoiceCapture.dictatePolishPreferenceKey))
        capture.setDictatePolish(false)
        #expect(!capture.dictatePolish)
        #expect(defaults.object(forKey: VoiceCapture.dictatePolishPreferenceKey) as? Bool == false)
    }
}
