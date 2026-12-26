import Foundation
import Grammar
import Testing
@testable import PascalLanguage

struct TokenNameGrammarAdoptionTests {
    @Test func publicAliasesPreserveGeneratedAndNullableProductions() throws {
        for source in [PascalLanguageKit.bundled.artifact.source,
                       "lexical { token VALUE = /[a-z]+/; } Start ::= VALUE [ VALUE ];"] {
            let artifact = try PascalLanguageKit.compile(source: source).artifact
            let productions: [PascalProductionDefinition] = artifact.productions
            #expect(productions.map(\.id) == productions.enumerated().map { "p\($0.offset):\($0.element.lhs)" })
            let expected = productions.map { production in
                Production(goal: NonTerminal(name: production.lhs), rule: production.rhs.map {
                    switch $0 {
                    case .terminal(let name): Symbol.terminal(Terminal(string: name))
                    case .nonterminal(let name): .nonTerminal(NonTerminal(name: name))
                    }
                })
            }
            #expect(artifact.tokenGrammar.runtimeGrammar().productions == expected)
            #expect(artifact.tokenGrammar.startSymbol == artifact.startSymbol)
            #expect(artifact.generatedNonterminals.allSatisfy { generated in
                productions.contains { $0.lhs == generated }
            })
            #expect(try JSONDecoder().decode([PascalProductionDefinition].self,
                from: JSONEncoder().encode(productions)) == productions)
        }
    }
}
