import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

final class CarriageRedesignTests: XCTestCase {
    func testStrikeEnvelopeIsFourPointsAndEndsWithoutSpring() {
        XCTAssertEqual(MechanicalStrike.lift(age:0),0)
        XCTAssertEqual(MechanicalStrike.lift(age:0.020),4,accuracy:0.0001)
        XCTAssertEqual(MechanicalStrike.lift(age:0.100),0)
        XCTAssertEqual(MechanicalStrike.lift(age:1),0)
        for i in 0...100 { XCTAssertTrue((0...4).contains(MechanicalStrike.lift(age:Double(i)/1000))) }
        let current = MechanicalStrike.lift(age:0.05)
        XCTAssertEqual(MechanicalStrike.lift(age:0,startingAt:current),current)
        XCTAssertLessThan(MechanicalStrike.lift(age:0.080),MechanicalStrike.lift(age:0.050))
    }
    @MainActor func testRepeatedTypingRetriggersOnlyLatestImpulseAndReducedMotionStopsLift() async throws {
        let feedback = TypingFeedbackController(), id = UUID()
        let settings = AtmosphereSettings()
        func event(_ cause: CaretUpdateCause) -> CaretUpdate {
            CaretUpdate(position:CaretPosition(x:20,y:8,utf16Index:1),documentID:id,cause:cause,timestamp:ProcessInfo.processInfo.systemUptime)
        }
        feedback.handle(event(.document),settings:settings,reduceMotion:false,enabled:true)
        feedback.handle(event(.typing),settings:settings,reduceMotion:false,enabled:true)
        try await Task.sleep(for:.milliseconds(25))
        XCTAssertGreaterThan(feedback.lift,0)
        for _ in 0..<20 { feedback.handle(event(.typing),settings:settings,reduceMotion:false,enabled:true) }
        XCTAssertLessThanOrEqual(feedback.lift,4)
        try await Task.sleep(for:.milliseconds(220))
        XCTAssertEqual(feedback.lift,0); XCTAssertEqual(feedback.strength,0)
        feedback.handle(event(.typing),settings:settings,reduceMotion:false,enabled:true)
        feedback.handle(event(.typing),settings:settings,reduceMotion:true,enabled:true)
        XCTAssertEqual(feedback.lift,0)
        for cause in [CaretUpdateCause.document,.navigation,.bulkEdit,.burst] {
            feedback.handle(event(cause),settings:settings,reduceMotion:false,enabled:true)
            XCTAssertEqual(feedback.lift,0)
        }
    }
    func testReturnOverridesRapidKeyTimingAndWrapUsesRealLineChange() {
        let id = UUID()
        var policy = CarriageMotionPolicy()
        func update(_ cause: CaretUpdateCause,_ t: Double,_ x: CGFloat,_ y: CGFloat) -> CaretUpdate {
            CaretUpdate(position:CaretPosition(x:x,y:y,utf16Index:0),documentID:id,cause:cause,timestamp:t)
        }
        _ = policy.duration(for:update(.document,0,5,8),reduceMotion:false)
        _ = policy.duration(for:update(.typing,1,90,8),reduceMotion:false)
        XCTAssertEqual(policy.duration(for:update(.lineBreak,1.02,5,30),reduceMotion:false),0.220)
        XCTAssertEqual(policy.duration(for:update(.typing,1.04,15,30),reduceMotion:false),0)
        XCTAssertEqual(policy.duration(for:update(.typing,2,5,55),reduceMotion:false),0.200)
        XCTAssertEqual(policy.duration(for:update(.lineBreak,3,5,80),reduceMotion:true),0)
    }
    func testAnimatedAssemblyBoundsStayBelowStationaryTextAndRailDoesNotMove() {
        for size in [CGSize(width:680,height:620),CGSize(width:900,height:700),CGSize(width:1200,height:800)] {
            let layout = EditorLayout(size:size), rail = layout.railY
            let textBottom = layout.inputY+layout.editorHeight
            // Whole 86pt model starts 57pt above rail; even its outer bounds clear the editor.
            XCTAssertGreaterThan(rail-57-MechanicalStrike.height,textBottom)
            XCTAssertGreaterThan(rail-54-MechanicalStrike.height,textBottom)
            XCTAssertEqual(layout.railY,size.height*0.88)
            XCTAssertEqual(layout.inputY,rail-115)
        }
    }
    func testSilhouetteScalesProportionallyWithoutClipping() {
        for model in CarriageModel.allCases {
            let shape = CarriageSilhouette(model:model)
            let a = shape.path(in:CGRect(x:0,y:0,width:146,height:86)).boundingRect
            let b = shape.path(in:CGRect(x:10,y:20,width:292,height:172)).boundingRect
            XCTAssertGreaterThanOrEqual(a.minY,0); XCTAssertLessThanOrEqual(a.maxX,146)
            XCTAssertEqual(b.width,a.width*2,accuracy:0.001)
            XCTAssertEqual(b.height,a.height*2,accuracy:0.001)
            XCTAssertEqual(b.minX,a.minX*2+10,accuracy:0.001)
            XCTAssertEqual(b.minY,a.minY*2+20,accuracy:0.001)
        }
    }
}
