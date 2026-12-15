import Testing
@testable import PlanetsCore

@Suite struct ConfigReviewTests {
    @Test func defaultAndCustomConfigsAreQuiet() throws {
        for text in [Config.defaultFileContents, "gaps = 6\nouter_gap = 3", "auto_update = false", """
            [shortcuts]
            "option+h" = "focus right"
            "mod+b" = "none"
            [keys]
            "alt+h" = "focus right"
            "option+b" = "off"
            """] {
            let review = ConfigReview(text)
            #expect(try review.result.get().warnings.isEmpty)
            #expect(review.issues.isEmpty)
        }
    }

    @Test func equivalentValuesAndModifierAliasesAreQuiet() throws {
        let review = ConfigReview("""
            shortcut_key = "option"
            gaps = 10
            [general]
            mod = "alt"
            [tiling]
            gaps = 10.0
            [mouse]
            modifier = "mod+control"
            drag_key = "ctrl+opt"
            """)
        #expect(try review.result.get().warnings.isEmpty)
        #expect(review.issues.isEmpty)
    }

    @Test func previousDefaultIsOptionalAndPreservesUnicodeCommentsAndLineEndings() throws {
        let text = "# 🪐\r\n[tiling]\r\n  'smart_gaps'  = false  # false is the old default\r\n"
        let review = ConfigReview(text)
        #expect(try !review.result.get().config.layout.smartGaps)
        #expect(try review.result.get().warnings.isEmpty)
        #expect(review.issues.map(\.conflict) == [false])
        let edited = try review.applying([0: 0])
        #expect(edited == "# 🪐\r\n[tiling]\r\n  'smart_gaps'  = true  # false is the old default\r\n")
        #expect(ConfigReview(edited).issues.isEmpty)
    }

    @Test func conflictingSettingsRespectPrecedenceAndEitherChoice() throws {
        let text = "smart_gaps = true\n[tiling]\nsmart_gaps = false # old"
        let doc = ConfigReview(text)
        #expect(try doc.result.get().config.layout.smartGaps)
        #expect(doc.issues.map(\.conflict) == [true])
        #expect(try Config.parse(text).warnings.count == 1)
        for index in 0...1 {
            let updated = try doc.applying([0: index])
            #expect(try Config.parse(updated).config.layout.smartGaps == (index == 1))
            #expect(!ConfigReview(updated).issues.contains { $0.conflict })
        }
    }

    @Test func keyAliasesDetectConflictingActionsIncludingUnbinding() throws {
        let text = """
            shortcut_key = "control"
            [keys]
            "mod+enter" = "balance"
            [shortcuts]
            "ctrl+return" = "off"
            """
        let doc = ConfigReview(text)
        #expect(doc.issues.map(\.conflict) == [true])
        #expect(try !doc.result.get().config.bindings.contains { $0.chord.key == "return" })
        let updated = try doc.applying([0: 0])
        #expect(try Config.parse(updated).config.bindings.contains { $0.chord.key == "return" && $0.command == .balance })
        #expect(ConfigReview(updated).issues.isEmpty)
    }

    @Test func duplicateKeysRequireAnExplicitChoice() throws {
        let text = "gaps = 1\ngaps = 4 # prefer"
        let doc = ConfigReview(text)
        #expect(throws: TOMLError.self) { try doc.result.get() }
        #expect(doc.issues.map(\.conflict) == [true])
        #expect(try doc.applying([0: 1]) == "# gaps = 1\ngaps = 4 # prefer")
        #expect(try doc.applying([0: 0]) == "gaps = 1\n# gaps = 4 # prefer")
        #expect(throws: TOMLError.self) { try ConfigReview(text + "\nx = ").applying([0: 0]) }
    }

    @Test func obsoleteSectionCleanupPreservesOtherTablesAndMultilineData() throws {
        let text = """
            [appearance]
            old = [
              "🪐",
              "x"
            ]
            # Notes
            [[rule]]
            app = "Mail"
            workspace = "3"
            [[rule]]
            app = "Music"
            workspace = "2"
            """
        let doc = ConfigReview(text)
        #expect(doc.issues.map(\.conflict) == [false])
        let updated = try doc.applying([0: 0])
        #expect(updated.contains("# [appearance]\n# old = [\n#   \"🪐\""))
        #expect(updated.contains("# Notes\n[[rule]]"))
        #expect(try Config.parse(updated).warnings.isEmpty)
        #expect(try Config.parse(updated).config == doc.result.get().config)
    }
}
