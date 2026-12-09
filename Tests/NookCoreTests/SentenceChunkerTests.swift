import Testing
@testable import NookCore

@Suite struct SentenceChunkerTests {
    /// Feeds every fragment, then flushes, and returns everything it would speak.
    private func speak(_ fragments: [String]) -> [String] {
        var c = SentenceChunker()
        var out = fragments.flatMap { c.feed($0) }
        if let rest = c.flush() { out.append(rest) }
        return out
    }

    @Test func splitsOnSentenceEnds() {
        #expect(speak(["It's sunny. Is it warm? Yes! Enjoy it."])
                == ["It's sunny.", "Is it warm?", "Yes!", "Enjoy it."])
    }

    @Test func sentencesSpanFragments() {
        var c = SentenceChunker()
        #expect(c.feed("The capital of Fra").isEmpty)
        #expect(c.feed("nce is Paris").isEmpty)
        #expect(c.feed(". It's lar") == ["The capital of France is Paris."])
        #expect(c.flush() == "It's lar")
    }

    @Test func waitsWhenTheBoundaryIsUndecided() {
        var c = SentenceChunker()
        // A trailing period might be "Mr." or "3." of "3.14": wait for more.
        #expect(c.feed("It costs 3.").isEmpty)
        #expect(c.feed("14 dollars. ").isEmpty)   // the next word decides
        #expect(c.feed("Cheap.") == ["It costs 3.14 dollars."])
        #expect(c.flush() == "Cheap.")
    }

    @Test func decimalsDoNotSplit() {
        #expect(speak(["Pi is about 3.14159 and e is 2.718."]) == ["Pi is about 3.14159 and e is 2.718."])
    }

    @Test func abbreviationsDoNotSplit() {
        #expect(speak(["Try a fruit, e.g. an apple. Done."]) == ["Try a fruit, e.g. an apple.", "Done."])
        #expect(speak(["Mr. Smith met Dr. Jones. They talked."]) == ["Mr. Smith met Dr. Jones.", "They talked."])
        #expect(speak(["J. R. R. Tolkien wrote it. Read it."]) == ["J. R. R. Tolkien wrote it.", "Read it."])
        #expect(speak(["Born in the U.S. in 1990. Then moved."]) == ["Born in the U.S. in 1990.", "Then moved."])
    }

    @Test func lowercaseAfterPeriodContinues() {
        #expect(speak(["It weighs approx. five kilos. Heavy."]) == ["It weighs approx. five kilos.", "Heavy."])
        #expect(speak(["Use the cmd. key then. Ok."]) == ["Use the cmd. key then.", "Ok."])
    }

    @Test func newlinesEndSentences() {
        #expect(speak(["First line\nSecond line\n\nThird"]) == ["First line", "Second line", "Third"])
    }

    @Test func closingQuotesAndBracketsStayWithTheSentence() {
        #expect(speak(["He said \"stop.\" Then left. (Really!) Yes."])
                == ["He said \"stop.\"", "Then left.", "(Really!)", "Yes."])
    }

    @Test func punctuationRunsAndEllipses() {
        #expect(speak(["Really?! Wow... Okay… Fine."]) == ["Really?!", "Wow...", "Okay…", "Fine."])
    }

    @Test func terminatorWithoutSpaceDoesNotSplit() {
        #expect(speak(["Visit example.com today."]) == ["Visit example.com today."])
    }

    @Test func emptyAndWhitespaceProduceNothing() {
        #expect(speak([]) == [])
        #expect(speak(["", "  ", "\n\n"]) == [])
    }

    @Test func flushClearsAndResetDrops() {
        var c = SentenceChunker()
        _ = c.feed("Half a thought")
        #expect(c.pending == "Half a thought")
        #expect(c.flush() == "Half a thought")
        #expect(c.flush() == nil)
        _ = c.feed("Something")
        c.reset()
        #expect(c.pending.isEmpty)
        #expect(c.flush() == nil)
    }

    @Test func characterByCharacterMatchesWholeText() {
        let text = "Mr. Lee paid 4.50 at 5 p.m. today. Was it worth it? Yes!\nBye."
        let whole = speak([text])
        let dribbled = speak(text.map { String($0) })
        #expect(whole == dribbled)
        #expect(whole == ["Mr. Lee paid 4.50 at 5 p.m. today.", "Was it worth it?", "Yes!", "Bye."])
    }
}
