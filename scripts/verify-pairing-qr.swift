import Foundation
import CoreImage
import CryptoKit

// Decode generated pixels with Apple's reader; never print the short-lived invitation.
guard CommandLine.arguments.count == 2,
      let expected = ProcessInfo.processInfo.environment["BOJI_QR_EXPECTED_SHA256"],
      let image = CIImage(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])),
      let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(), options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]),
      let text = (detector.features(in: image).first as? CIQRCodeFeature)?.messageString else {
    fatalError("二维码图像无法解码。")
}
let actual = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
guard actual == expected else { fatalError("二维码图像与邀请不一致。") }
print("二维码图像解码通过。")
