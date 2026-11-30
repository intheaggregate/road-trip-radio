import XCTest
@testable import RadioEngine

final class StartDeviceTests: XCTestCase {
    private func device(_ id: String, phone: Bool = true, active: Bool = false) -> Device {
        Device(id:id,name:id,type:phone ? "Smartphone" : "Speaker",active:active)
    }

    func testContinueActivePhoneWithoutRestartingOrChoosingAnotherPhone() throws {
        let phone = device("phone",active:true), other = device("other")
        XCTAssertEqual(try StartDevice.choose(available:[other,phone],selected:"",current:phone,playing:true),.use(phone))
    }
    func testSingleIdlePhoneRequiresConfirmedIdentity() throws {
        let phone = device("phone"), speaker = device("speaker",phone:false)
        XCTAssertEqual(try StartDevice.choose(available:[speaker,phone],selected:"",current:nil,playing:false),.confirm(phone))
        XCTAssertEqual(try StartDevice.choose(available:[speaker,phone],selected:"",current:nil,playing:false,confirmed:"phone"),.use(phone))
        XCTAssertThrowsError(try StartDevice.choose(available:[device("replacement")],selected:"",current:nil,playing:false,confirmed:"phone"))
    }
    func testNoAutomaticTakeoverOfAnotherPlayerOrGuessAmongPhones() {
        let a = device("a"), b = device("b"), speaker = device("speaker",phone:false,active:true)
        XCTAssertThrowsError(try StartDevice.choose(available:[a,speaker],selected:"",current:speaker,playing:true))
        XCTAssertThrowsError(try StartDevice.choose(available:[a],selected:"",current:nil,playing:true))
        XCTAssertThrowsError(try StartDevice.choose(available:[a,b],selected:"",current:nil,playing:false))
        XCTAssertThrowsError(try StartDevice.choose(available:[speaker],selected:"",current:nil,playing:false))
    }
    func testExplicitDeviceRespectsAccountSelectionAndConfirmsInterruptions() throws {
        let phone = device("phone",active:true), speaker = device("speaker",phone:false)
        XCTAssertEqual(try StartDevice.choose(available:[phone,speaker],selected:"speaker",current:nil,playing:false),.use(speaker))
        XCTAssertEqual(try StartDevice.choose(available:[phone,speaker],selected:"speaker",current:phone,playing:true),.confirm(speaker))
        XCTAssertEqual(try StartDevice.choose(available:[phone,speaker],selected:"speaker",current:phone,playing:true,confirmed:"speaker"),.use(speaker))
        XCTAssertThrowsError(try StartDevice.choose(available:[phone],selected:"speaker",current:nil,playing:false))
    }
}
