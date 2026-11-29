import Foundation
import Security
import CryptoKit

guard CommandLine.arguments.count >= 2 else { fputs("Expected a Developer ID certificate fingerprint.\n",stderr); exit(1) }
let expectedFingerprint = CommandLine.arguments[1].uppercased()
guard expectedFingerprint.count == 40 && expectedFingerprint.allSatisfy({ $0.isHexDigit }) else { fputs("Invalid certificate fingerprint.\n",stderr); exit(1) }
let query: [CFString:Any] = [kSecClass:kSecClassIdentity, kSecReturnRef:true, kSecMatchLimit:kSecMatchLimitAll]
var raw: CFTypeRef?
let status = SecItemCopyMatching(query as CFDictionary,&raw)
guard status == errSecSuccess else { fputs("Could not list signing identities (\(status)).\n",stderr); exit(1) }
let identities = (raw as? [SecIdentity]) ?? (raw.map { [$0 as! SecIdentity] } ?? [])
var selected: SecIdentity?
for identity in identities {
    var cert: SecCertificate?
    guard SecIdentityCopyCertificate(identity,&cert) == errSecSuccess, let cert else {continue}
    let digest = Insecure.SHA1.hash(data: SecCertificateCopyData(cert) as Data).map { String(format:"%02X",$0) }.joined()
    if digest == expectedFingerprint { selected = identity; break }
}
guard let identity=selected else { fputs("The AFIRINGE Developer ID identity was not found.\n",stderr); exit(1) }
if CommandLine.arguments.contains("--check") { print("The expected Developer ID identity is available."); exit(0) }
guard let password=readLine(), !password.isEmpty else {fputs("Missing export passphrase.\n",stderr);exit(1)}
var options=SecItemImportExportKeyParameters()
options.version=0
let passphrase: CFTypeRef = password as CFTypeRef
options.passphrase = Unmanaged.passUnretained(passphrase)
var exported: CFData?
let exportedStatus = withExtendedLifetime(passphrase) {
    SecItemExport(identity, .formatPKCS12, [], &options, &exported)
}
guard exportedStatus == errSecSuccess, let data = exported as Data? else { fputs("Could not export the selected identity (\(exportedStatus)).\n",stderr); exit(1) }
FileHandle.standardOutput.write(Data(data.base64EncodedString().utf8))
