import Foundation
import Testing
@testable import Rasc

/// A phrase said twice by accident keeps one copy; a repeat that means something stays. The sentences that
/// stay include every shape the rule got wrong on 6.6 million words of written English, Portuguese and Spanish.
struct VoiceRestartsTests {
    @Test(arguments: [
        ("Did you did you feed the dog yet?", "Did you feed the dog yet?"),
        ("Move the move the budget section up.", "Move the budget section up."),
        ("Plain terms? I keep I keep seeing it come up.", "Plain terms? I keep seeing it come up."),
        ("It's still it's still dripping.", "It's still dripping."),
        ("honestly they're they're not upset", "honestly they're not upset"),
        ("Hi, I'm I'm returning the modem", "Hi, I'm returning the modem"),
        ("I'm so I'm so proud of you, babe.", "I'm so proud of you, babe."),
        ("We're down to down to eight bags", "We're down to eight bags"),
        ("I'm I'm I'm I'm very unsure about it", "I'm very unsure about it"),
        ("I think I think I know.", "I think I know."),
        ("It was it was it was great.", "It was great."),
        ("O meu o meu carro quebrou.", "O meu carro quebrou."),
        ("A gente a gente vai precisar.", "A gente vai precisar."),
        ("Eu acho que eu acho que dá.", "Eu acho que dá."),
        ("Tá na na estante de cima.", "Tá na estante de cima."),
        ("Isso é pra pra amanhã.", "Isso é pra amanhã."),
        ("Você você precisa ver.", "Você precisa ver."),
        ("É é isso mesmo.", "É isso mesmo."),
        ("Yo creo que yo creo que llegamos tarde.", "Yo creo que llegamos tarde."),
        ("La reunión la reunión es el jueves.", "La reunión es el jueves."),
        ("Vamos al al banco.", "Vamos al banco."),
        ("Preciso fazer o fazer o deploy hoje.", "Preciso fazer o deploy hoje."),
        ("Can you can you rebase a branch hoje?", "Can you rebase a branch hoje?"),
    ])
    func rewrites(input: String, expected: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == expected)
    }

    @Test(arguments: [
        "We went step by step by the book.",
        "It gets more and more and more expensive.",
        "And more and more people are leaving.",
        "He is a friend of a friend of mine.",
        "If you can you can come with us.",
        "Everything I do I do it for you.",
        "The problem I have I have to solve today.",
        "What do I need to do to do that?",
        "Give the dog the dog food.",
        "The day after the day after tomorrow.",
        "I'll do this this week.",
        "I'll tell you you are right.",
        "The code is one two one two three.",
        "Thank you thank you so much.",
        "Come on come on let's go.",
        "no no no no don't",
        "very very very very good",
        "In New York New York style pizza is king.",
        "It goes on and on and on about it.",
        "Face to face to talk is better.",
        "as well as well known authors",
        "side by side by the door",
        "What it is it is not clear.",
        "a hole in a hole in the ground",
        "I know that that is true.",
        "He had had enough.",
        "Quando eu vou eu vou de carro.",
        "Quando eu nasci eu nasci em Indianópolis.",
        "Dia a dia a gente aprende.",
        "Passo a passo a equipe melhorou.",
        "Se ele puder ele puder vir melhor.",
        "Tudo que eu faço eu faço bem.",
        "O que que é isso?",
        "Ele para para pensar.",
        "Amigo do amigo do meu pai.",
        "Dois a dois a gente entra.",
        "Eu acho, eu acho que dá.",
        "Isso é bom para a gente a gente sabe.",
        "mais e mais e mais gente",
        "Cara a cara a gente resolve.",
        "Paso a paso a la gente le gustó.",
        "Cuando voy voy en coche.",
        "Que sí que sí quiero.",
        "Poco a poco a todos les gusta.",
        "Si tú puedes tú puedes venir.",
        "Clique em Pedir Permissão para pedir permissão para enviar.",
        "Click Revert to revert to the previous setting.",
        "Ele pesa mais do que a que a loja vendeu.",
        "Nem o locutor nem o ouvinte. O ouvinte nem o vê.",
    ])
    func stays(input: String) {
        #expect(VoiceTranscriptSanitizer.clean(input) == input)
    }
}
