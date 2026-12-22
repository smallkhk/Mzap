import XCTest
@testable import Nora

final class TransferTests: XCTestCase {
    func testExactAmountsAndBounds() {
        XCTAssertEqual(ExactAmount.baseUnits("0001.000001", decimals: 6), "1000001")
        XCTAssertEqual(ExactAmount.baseUnits("9007199254740993", decimals: 6), "9007199254740993000000")
        for invalid in ["0", "0.0", "-1", "1e2", "1,2", "1.", ".5", "1.0000001", "1\n", " 1"] {
            XCTAssertNil(ExactAmount.baseUnits(invalid, decimals: 6), invalid)
        }
        XCTAssertFalse(ExactAmount.fits("100", within: "99"))
        XCTAssertTrue(ExactAmount.fits("100", within: "000100"))
    }

    func testAddressShapeDoesNotAcceptCrossChainOrPaymentURI() {
        XCTAssertTrue(FixtureAPI.tron.accepts(FixtureAPI.recipient))
        XCTAssertFalse(FixtureAPI.evm.accepts(FixtureAPI.recipient))
        XCTAssertFalse(FixtureAPI.tron.accepts("tron:\(FixtureAPI.recipient)?amount=1"))
    }

    func testBindingAndFixtureIdempotence() async throws {
        let api = FixtureAPI()
        let quote = try await api.prepare(assetID: FixtureAPI.token.id, recipient: FixtureAPI.recipient, amount: "12.5")
        XCTAssertTrue(quote.binds(FixtureAPI.token, sender: FixtureAPI.sender, recipient: FixtureAPI.recipient, raw: "12500000"))
        XCTAssertFalse(quote.binds(FixtureAPI.trx, sender: FixtureAPI.sender, recipient: FixtureAPI.recipient, raw: "12500000"))
        let first = try await api.confirm(quote.id)
        let second = try await api.confirm(quote.id)
        XCTAssertEqual(first.id, second.id)
        let history = await api.history()
        XCTAssertEqual(history.count, 1)
        XCTAssertFalse(history.first?.verified ?? true)
    }

    func testEndpointRejectsCredentialsAndHTTP() {
        XCTAssertThrowsError(try Endpoint("http://example.com"))
        XCTAssertThrowsError(try Endpoint("https://token@example.com"))
        XCTAssertThrowsError(try Endpoint("https://example.com/path"))
        XCTAssertNoThrow(try Endpoint("https://example.com"))
    }
}

final class TronMetadataTests: XCTestCase {
    func testResourceAccountingAndBroadcastIdentity() {
        XCTAssertEqual(TronNode.expectedBurn(energy: 64_000, availableEnergy: 14_000, energyPrice: 100,
                                            bandwidth: 285, availableBandwidth: 300, bytePrice: 1000), 5_000_000)
        XCTAssertEqual(TronNode.expectedBurn(energy: 0, availableEnergy: 0, energyPrice: 100,
                                            bandwidth: 285, availableBandwidth: 40, bytePrice: 1000), 285_000)
        XCTAssertTrue(TronNode.acceptsBroadcast(true, returnedID: nil, originalID: "abcd"))
        XCTAssertTrue(TronNode.acceptsBroadcast(true, returnedID: "ABCD", originalID: "abcd"))
        XCTAssertFalse(TronNode.acceptsBroadcast(true, returnedID: "bbbb", originalID: "abcd"))
        XCTAssertFalse(TronNode.acceptsBroadcast(false, returnedID: "abcd", originalID: "abcd"))
    }

    func testAcknowledgedPendingDoesNotBlockAnotherSend() {
        XCTAssertTrue(DeviceTronAttempt.State.checking.blocksNewSend)
        XCTAssertFalse(DeviceTronAttempt.State.pending.blocksNewSend)
        XCTAssertFalse(DeviceTronAttempt.State.confirmed.blocksNewSend)
        XCTAssertTrue(DeviceTronAttempt.State.pending.outstanding)
        XCTAssertNotNil(TronNode.chainstackURL("https://tron-mainnet.core.chainstack.com/example"))
        XCTAssertNil(TronNode.chainstackURL("https://chainstack.com.example.com/example"))
        XCTAssertNil(TronNode.chainstackURL("http://tron-mainnet.core.chainstack.com/example"))
    }

    func testStandardAndLegacyMetadata() {
        let head = String(repeating: "0", count: 62) + "20"
        let length = String(repeating: "0", count: 63) + "4"
        let body = "55534454" + String(repeating: "0", count: 56)
        XCTAssertEqual(TronNode.metadataText(head + length + body), "USDT")
        XCTAssertEqual(TronNode.metadataText(body), "USDT")
        XCTAssertNil(TronNode.metadataText(head + String(repeating: "f", count: 64) + body))
    }
}
