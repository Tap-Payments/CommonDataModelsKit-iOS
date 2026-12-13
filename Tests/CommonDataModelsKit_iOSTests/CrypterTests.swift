//
//  CrypterTests.swift
//  CommonDataModelsKit_iOSTests
//

import XCTest
import Security
@testable import CommonDataModelsKit_iOS

/// Round-trip tests for `Crypter`: encrypt with the public key the way the SDK does, decrypt with
/// the matching private key the way Tap's server does (RSA PKCS#1 v1.5, block by block).
/// Keys are generated per test, so no private key is stored in the repository.
final class CrypterTests: XCTestCase {

    func testRoundTripWithSubjectPublicKeyInfoPEM() throws {
        let keys = try makeKeyPair()
        let pem = pemPublicKey(spki(fromPKCS1: keys.publicPKCS1))
        let clear = "{\"number\":\"5123450000000008\",\"exp_month\":\"01\",\"exp_year\":\"39\",\"cvc\":\"100\"}"

        let encrypted = try XCTUnwrap(Crypter.encrypt(clear, using: pem))

        XCTAssertEqual(try decrypt(encrypted, with: keys.privateKey), clear)
    }

    func testRoundTripWithBarePKCS1Base64() throws {
        let keys = try makeKeyPair()
        let clear = "card holder name"

        let encrypted = try XCTUnwrap(Crypter.encrypt(clear, using: keys.publicPKCS1.base64EncodedString()))

        XCTAssertEqual(try decrypt(encrypted, with: keys.privateKey), clear)
    }

    func testRoundTripLongerThanOneRSABlock() throws {
        let keys = try makeKeyPair()
        let pem = pemPublicKey(spki(fromPKCS1: keys.publicPKCS1))
        // 2048-bit key: 245 bytes fit in one PKCS#1 block, so this needs three blocks.
        let clear = String(repeating: "0123456789", count: 60)

        let encrypted = try XCTUnwrap(Crypter.encrypt(clear, using: pem))

        XCTAssertEqual(Data(base64Encoded: encrypted)?.count, 3 * 256)
        XCTAssertEqual(try decrypt(encrypted, with: keys.privateKey), clear)
    }

    func testOutputNeverEndsWithAA() throws {
        let keys = try makeKeyPair()
        let pem = pemPublicKey(spki(fromPKCS1: keys.publicPKCS1))
        for _ in 0..<50 {
            let encrypted = try XCTUnwrap(Crypter.encrypt("x", using: pem))
            XCTAssertFalse(encrypted.hasSuffix("AA=="))
        }
    }

    func testRoundTripWith4096BitKey() throws {
        let keys = try makeKeyPair(bits: 4096)
        let pem = pemPublicKey(spki(fromPKCS1: keys.publicPKCS1))
        let clear = "4096-bit key"

        let encrypted = try XCTUnwrap(Crypter.encrypt(clear, using: pem))

        XCTAssertEqual(try decrypt(encrypted, with: keys.privateKey), clear)
    }

    func testInvalidKeyReturnsNil() {
        XCTAssertNil(Crypter.encrypt("x", using: ""))
        XCTAssertNil(Crypter.encrypt("x", using: "not a key"))
        XCTAssertNil(Crypter.encrypt("x", using: "-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----"))
    }

    // MARK: - Helpers

    private func makeKeyPair(bits: Int = 2048) throws -> (privateKey: SecKey, publicPKCS1: Data) {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: bits
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let publicKey = SecKeyCopyPublicKey(privateKey),
              let pkcs1 = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw error?.takeRetainedValue() ?? NSError(domain: "CrypterTests", code: 1)
        }
        return (privateKey, pkcs1)
    }

    /// Wraps a PKCS#1 RSAPublicKey in an X.509 SubjectPublicKeyInfo, the format of
    /// "-----BEGIN PUBLIC KEY-----" PEM files.
    private func spki(fromPKCS1 pkcs1: Data) -> Data {
        let rsaAlgorithmIdentifier: [UInt8] = [0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00]
        let bitString = [0x03] + derLength(pkcs1.count + 1) + [0x00] + [UInt8](pkcs1)
        let body = rsaAlgorithmIdentifier + bitString
        return Data([0x30] + derLength(body.count) + body)
    }

    private func derLength(_ length: Int) -> [UInt8] {
        if length < 0x80 { return [UInt8(length)] }
        var bytes: [UInt8] = []
        var value = length
        while value > 0 { bytes.insert(UInt8(value & 0xFF), at: 0); value >>= 8 }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    private func pemPublicKey(_ der: Data) -> String {
        "-----BEGIN PUBLIC KEY-----\n" + der.base64EncodedString(options: .lineLength64Characters) + "\n-----END PUBLIC KEY-----\n"
    }

    private func decrypt(_ base64: String, with privateKey: SecKey) throws -> String? {
        let cipher = try XCTUnwrap(Data(base64Encoded: base64))
        let blockSize = SecKeyGetBlockSize(privateKey)
        XCTAssertEqual(cipher.count % blockSize, 0)
        var clear = Data()
        var offset = 0
        while offset < cipher.count {
            var error: Unmanaged<CFError>?
            let block = cipher.subdata(in: offset..<(offset + blockSize))
            guard let plain = SecKeyCreateDecryptedData(privateKey, .rsaEncryptionPKCS1, block as CFData, &error) as Data? else {
                throw error?.takeRetainedValue() ?? NSError(domain: "CrypterTests", code: 2)
            }
            clear.append(plain)
            offset += blockSize
        }
        return String(data: clear, encoding: .utf8)
    }
}
