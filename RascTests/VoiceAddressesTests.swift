import Foundation
import Testing
@testable import Rasc
@testable import RascCore

/// Dictated emails and web addresses, in the spellings the speech model writes.
struct VoiceAddressesTests {
    @Test(arguments: [
        ("My email is anna.silva at empresa.com.", "My email is anna.silva@empresa.com."),
        ("contact Priya Raman at Priya.raman at northwind.io for anything", "contact Priya Raman at priya.raman@northwind.io for anything"),
        ("The username should be ops at northwind.io.", "The username should be ops@northwind.io."),
        ("My email is rafael at northwind.io.", "My email is rafael@northwind.io."),
        ("The email is rafael at gmail.com.", "The email is rafael@gmail.com."),
        ("Our address is hello at northwind.io.", "Our address is hello@northwind.io."),
        ("email me at fooddrive at eastsidehelps dot org.", "email me at fooddrive@eastsidehelps.org."),
        ("my email is d.remirez at example.com.", "my email is d.remirez@example.com."),
        ("You can reach me at rafa92 at gmail.com.", "You can reach me at rafa92@gmail.com."),
        ("Send it to rafa92 at gmail.com.", "Send it to rafa92@gmail.com."),
        ("Her username is d underscore Ramirez at example.com.", "Her username is d_ramirez@example.com."),
        ("Send an email to billing at northwind.io today.", "Send an email to billing@northwind.io today."),
        ("Meu e-mail é ana.silva arroba empresa.com", "Meu e-mail é ana.silva@empresa.com"),
        ("Meu email é arra.silva arrobaempresa.com", "Meu email é arra.silva@empresa.com"),
        ("Manda para financeiro arroba padaria.com.br até sexta.", "Manda para financeiro@padaria.com.br até sexta."),
        ("Escreve para João.costa arroba northwind.io.", "Escreve para joao.costa@northwind.io."),
        ("O e-mail é ana ponto silva arroba empresa ponto com.", "O e-mail é ana.silva@empresa.com."),
        ("Mi correo es ana.silva arroba empresa.com.", "Mi correo es ana.silva@empresa.com."),
        ("Escribe a soporte arroba panaderia.com.mx", "Escribe a soporte@panaderia.com.mx"),
        ("Manda o link pro ops arroba northwind.io before Friday.", "Manda o link pro ops@northwind.io before Friday."),
        ("Go to fieldbook.app slash new and sign up.", "Go to fieldbook.app/new and sign up."),
        ("Link is summit.northwind.io slash register. So go.", "Link is summit.northwind.io/register. So go."),
        ("Open github.com slash rasc slash app", "Open github.com/rasc/app"),
        ("abre github.com barra rasc barra app", "abre github.com/rasc/app"),
        ("Entra en fieldbook.app barra nuevo y crea.", "Entra en fieldbook.app/nuevo y crea."),
    ])
    func rewrites(input: String, expected: String) {
        #expect(VoiceAddresses.format(input) == expected)
    }

    @Test(arguments: [
        "Look at github.com tomorrow.",
        "The username is taken at github.com already.",
        "The login is slow at github.com today.",
        "My email is full at outlook.com again.",
        "The email address field at github.com is broken.",
        "The username policy at northwind.io changed.",
        "Meet me at example.com headquarters.",
        "Contact us at example.com for details.",
        "Contact support at example.com for details.",
        "I sent an email to Maria at booking.com yesterday.",
        "She does email marketing at example.com.",
        "Our login page is down at example.com.",
        "You'll get an email to confirm at example.com.",
        "Email everyone at example.com.",
        "We use Next.js at vercel.com and it works.",
        "We shipped 2.5 at example.com.",
        "I read fieldbook.app at example.com.",
        "Upload the README.md at github.com.",
        "The meeting is at 3.30 at example.com.",
        "On example.com slash the budget.",
        "Under budget slash 2026.",
        "At slash points to the src folder.",
        "Email me at noon at example.com.",
        "Reach me at work at example.com.",
        "The dot-com bubble burst in 2000.",
        "The benefits portal is benefits.acme.co.",
        "The email is hosted at example.com.",
        "already ana@empresa.com here",
        "GPT4 at openai.com is fine",
        "Hoje eu vou bater ponto com atraso.",
        "Esse ponto com certeza é importante.",
        "Me segue, é arroba rafa.fotos.",
        "Me segue no Instagram, é arroba rasc.app.",
        "Compra uma arroba de boi em sitio.com.",
        "No site.com barra de busca some.",
        "A barra lateral do fieldbook.app sumiu.",
        "Dá uma olhada no github.com amanhã.",
        "Custa 4.40 at the store.",
        "Me liga no 11 98765 4321.",
        "Ese punto con tu hermano ya está claro.",
        "Mira github.com mañana.",
        "Crie um endereço de e-mail @icloud.com gratuito.",
        "Um endereço arroba icloud.com resolve.",
    ])
    func stays(input: String) {
        #expect(VoiceAddresses.format(input) == input)
    }

    @Test func customWordsLeaveAWrittenAddressAlone() {
        let words = [VoiceCustomWord(id: UUID(), term: "GitHub", alias: nil, createdAt: Date())]
        let glossary = VoiceGlossary(words: words)
        #expect(glossary.correct("Look at github.com, then github.") { _ in false } == "Look at github.com, then GitHub.")
        #expect(glossary.correct("Mail ops@github.com today.") { _ in false } == "Mail ops@github.com today.")
        #expect(VoiceAddresses.ranges(in: "No address here. None at 4.40.").isEmpty)
    }
}
