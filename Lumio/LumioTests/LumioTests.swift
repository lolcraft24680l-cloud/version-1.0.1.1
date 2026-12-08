import XCTest
@testable import Lumio

final class MathExpressionTests: XCTestCase {
    func testPolynomial() {
        let f = MathExpression("x^2 - 4")
        XCTAssertNotNil(f)
        XCTAssertEqual(f!.evaluate(3), 5, accuracy: 1e-9)
    }

    func testImplicitMultiplicationAndFunctions() {
        XCTAssertEqual(MathExpression("2x+1")!.evaluate(2), 5, accuracy: 1e-9)
        XCTAssertEqual(MathExpression("sin(pi/2)")!.evaluate(0), 1, accuracy: 1e-9)
        XCTAssertEqual(MathExpression("f(x) = 3(x+1)")!.evaluate(1), 6, accuracy: 1e-9)
        XCTAssertEqual(MathExpression("x²")!.evaluate(4), 16, accuracy: 1e-9)
    }

    func testInvalid() {
        XCTAssertNil(MathExpression("2+*"))
    }
}

final class LearningEngineTests: XCTestCase {
    func testSM2IntervalsGrow() {
        let t = Topic(title: "Mitose", subjectID: nil, documentIDs: [], summary: "")
        LearningEngine.review(t, quality: 5)
        XCTAssertEqual(t.intervalDays, 1)
        LearningEngine.review(t, quality: 5)
        XCTAssertEqual(t.intervalDays, 3)
        LearningEngine.review(t, quality: 5)
        XCTAssertGreaterThan(t.intervalDays, 3)
        XCTAssertGreaterThan(t.mastery, 0.5)
    }

    func testBadAnswerResets() {
        let t = Topic(title: "Meiose", subjectID: nil, documentIDs: [], summary: "")
        LearningEngine.review(t, quality: 5)
        LearningEngine.review(t, quality: 1)
        XCTAssertEqual(t.repetitions, 0)
        XCTAssertLessThanOrEqual(t.intervalDays, 1)
    }

    func testGrades() {
        XCTAssertEqual(LearningEngine.germanGrade(0.95), "1")
        XCTAssertEqual(LearningEngine.germanGrade(0.55), "4")
        XCTAssertEqual(LearningEngine.germanGrade(0.1), "6")
    }
}

final class QuizLogicTests: XCTestCase {
    func testFuzzyMatching() {
        XCTAssertTrue(QuizSession.fuzzyEqual("Metaphase", "metaphase"))
        XCTAssertTrue(QuizSession.fuzzyEqual("Chromosomn", "Chromosomen"))
        XCTAssertFalse(QuizSession.fuzzyEqual("Anaphase", "Telophase"))
    }

    func testNormalizerMapsLetterAnswer() {
        let d = QuestionDraft(type: "multipleChoice", prompt: "Welche Phase?", options: ["Prophase", "Metaphase", "Anaphase"],
                              answer: "B", explanation: "", page: 1, difficulty: 2)
        let n = QuestionNormalizer.normalize(d, type: .multipleChoice)
        XCTAssertEqual(n?.answer, "Metaphase")
    }

    func testClozeGetsGap() {
        let d = QuestionDraft(type: "cloze", prompt: "Die Mitose ist eine Zellteilung.", options: [],
                              answer: "Mitose", explanation: "", page: nil, difficulty: 1)
        XCTAssertTrue(QuestionNormalizer.normalize(d, type: .cloze)!.prompt.contains("____"))
    }

    func testTypeParsing() {
        XCTAssertEqual(QuestionNormalizer.type(from: "true_false"), .trueFalse)
        XCTAssertEqual(QuestionNormalizer.type(from: "Lückentext"), .cloze)
    }
}

final class RetrieverTests: XCTestCase {
    func testKeywordSearchFindsRightChunk() {
        let id = UUID()
        let chunks = [
            DocChunk(documentID: id, page: 1, order: 0, text: "Die Photosynthese findet in den Chloroplasten statt."),
            DocChunk(documentID: id, page: 2, order: 1, text: "Bei der Mitose entstehen zwei genetisch identische Tochterzellen.")
        ]
        let hits = Retriever.shared.search("Was passiert bei der Mitose?", in: chunks)
        XCTAssertEqual(hits.first?.chunk.page, 2)
    }

    func testPageDetection() {
        XCTAssertEqual(TutorService.pageNumber(in: "Erkläre mir Seite 12."), 12)
    }

    func testGroqJSONExtraction() {
        XCTAssertEqual(GroqClient.extractJSON("```json\n{\"a\":1}\n```"), "{\"a\":1}")
        XCTAssertEqual(GroqClient.retryHint(in: "Please try again in 7.5s."), 8.0)
    }

    func testCalculator() {
        XCTAssertEqual(Calc.evaluate("2+3×4"), 14)
        XCTAssertEqual(Calc.evaluate("(2+3)×4"), 20)
        XCTAssertEqual(Calc.evaluate("1000×3,5%"), 35)
        XCTAssertEqual(Calc.evaluate("2^3"), 8)
        XCTAssertNil(Calc.evaluate("5÷0"))
        XCTAssertNil(Calc.evaluate("3+"))
    }

    @MainActor func testNumberAnswers() {
        XCTAssertEqual(QuizSession.number(in: "1.234,50 €"), 1234.5)
        XCTAssertEqual(QuizSession.number(in: "Die Zinsen betragen 87,5 €"), 87.5)
        XCTAssertTrue(QuizSession.fuzzyEqual("125 €", "125,00 Euro"))
    }

    func testLevels() {
        XCTAssertEqual(ProfileStore.level(for: 0).number, 1)
        XCTAssertEqual(ProfileStore.level(for: 260).title, "Fleißig")
        XCTAssertEqual(ProfileStore.level(for: 8000).title, "Legende 2")
    }
}
