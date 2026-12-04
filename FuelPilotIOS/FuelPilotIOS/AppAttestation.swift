import CryptoKit
import DeviceCheck
import Foundation
import Security

private enum AppAttestationError: LocalizedError {
    case unsupported
    case invalidServiceURL
    case validationFailed
    case service(String)

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return "Este iPhone no puede validar la instalación de FuelPilot."
        case .invalidServiceURL:
            return "El servicio seguro de FuelPilot no está configurado en esta compilación."
        case .validationFailed:
            return "No se pudo validar esta instalación de FuelPilot. Intenta actualizar de nuevo."
        case .service(let message):
            return message
        }
    }
}

private struct AppAttestChallenge: Decodable {
    let challenge: String
}

private struct AppAttestEnvelope: Encodable {
    let challenge: String
    let keyId: String
    let attestation: String
}

/// Keeps the App Attest private key on the device and proves each API request
/// to our server. No provider or ChatGPT credentials ever enter this app.
actor AppAttestationClient {
    static let shared = AppAttestationClient()

    private let service = DCAppAttestService.shared
    private let keychainAccount = "fuelpilot.app-attest.key-id"

    func data(for originalRequest: URLRequest) async throws -> (Data, URLResponse) {
        #if DEBUG
        if let token = developmentAccessToken() {
            var request = originalRequest
            request.setValue(token, forHTTPHeaderField: "X-FuelPilot-Development-Token")
            return try await URLSession.shared.data(for: request)
        }
        #endif
        return try await data(for: originalRequest, mayReattest: true)
    }

    #if DEBUG
    private func developmentAccessToken() -> String? {
        let environmentToken = ProcessInfo.processInfo.environment["FUELPILOT_DEVELOPMENT_ACCESS_TOKEN"]
        let configuredToken = environmentToken ?? (Bundle.main.object(forInfoDictionaryKey: "FuelPilotDevelopmentAccessToken") as? String)
        guard let token = configuredToken?.trimmingCharacters(in: .whitespacesAndNewlines), token.count >= 32, !token.contains("$(") else { return nil }
        return token
    }
    #endif

    private func data(for originalRequest: URLRequest, mayReattest: Bool) async throws -> (Data, URLResponse) {
        guard originalRequest.httpMethod?.uppercased() == "GET", let requestURL = originalRequest.url else {
            throw AppAttestationError.validationFailed
        }

        let keyId = try await validatedKey(for: requestURL)
        let challenge = try await issueChallenge(for: requestURL, purpose: "request")
        let payload = canonicalRequestPayload(for: originalRequest, challenge: challenge)
        let assertion = try await generateAssertion(keyId: keyId, payload: payload)

        var signedRequest = originalRequest
        signedRequest.setValue(keyId, forHTTPHeaderField: "X-FuelPilot-Key-Id")
        signedRequest.setValue(assertion.base64EncodedString(), forHTTPHeaderField: "X-FuelPilot-Assertion")
        signedRequest.setValue(challenge, forHTTPHeaderField: "X-FuelPilot-Challenge")
        let result = try await URLSession.shared.data(for: signedRequest)

        if let response = result.1 as? HTTPURLResponse, response.statusCode == 401, mayReattest {
            deleteStoredKey()
            return try await data(for: originalRequest, mayReattest: false)
        }
        return result
    }

    /// This string is also validated verbatim in backend/app-attest.ts.
    private func canonicalRequestPayload(for request: URLRequest, challenge: String) -> Data {
        guard let url = request.url else { return Data() }
        let method = (request.httpMethod ?? "GET").uppercased()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""
        return Data("\(method)\n\(url.path)\n\(query)\n\(challenge)".utf8)
    }

    private func validatedKey(for requestURL: URL) async throws -> String {
        if let keyId = storedKey(), !keyId.isEmpty { return keyId }
        guard service.isSupported else { throw AppAttestationError.unsupported }

        let challenge = try await issueChallenge(for: requestURL, purpose: "attestation")
        let keyId = try await generateKey()
        let attestation = try await attest(keyId: keyId, challenge: Data(challenge.utf8))
        try await register(keyId: keyId, challenge: challenge, attestation: attestation, requestURL: requestURL)
        storeKey(keyId)
        return keyId
    }

    private func issueChallenge(for requestURL: URL, purpose: String) async throws -> String {
        guard var components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false) else {
            throw AppAttestationError.invalidServiceURL
        }
        components.path = "/api/auth/challenge"
        components.queryItems = [URLQueryItem(name: "purpose", value: purpose)]
        guard let url = components.url else { throw AppAttestationError.invalidServiceURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppAttestationError.validationFailed }
        guard http.statusCode == 200, let decoded = try? JSONDecoder().decode(AppAttestChallenge.self, from: data), decoded.challenge.count >= 32 else {
            throw serverError(from: data, fallback: .validationFailed)
        }
        return decoded.challenge
    }

    private func register(keyId: String, challenge: String, attestation: Data, requestURL: URL) async throws {
        guard var components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false) else {
            throw AppAttestationError.invalidServiceURL
        }
        components.path = "/api/auth/attest"
        components.query = nil
        guard let url = components.url else { throw AppAttestationError.invalidServiceURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(AppAttestEnvelope(
            challenge: challenge,
            keyId: keyId,
            attestation: attestation.base64EncodedString()
        ))
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 204 else {
            throw serverError(from: data, fallback: .validationFailed)
        }
    }

    private func serverError(from data: Data, fallback: AppAttestationError) -> AppAttestationError {
        struct ErrorEnvelope: Decodable { let error: String }
        if let error = try? JSONDecoder().decode(ErrorEnvelope.self, from: data), !error.error.isEmpty {
            return .service(error.error)
        }
        return fallback
    }

    private func generateKey() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            service.generateKey { keyId, error in
                if let error { continuation.resume(throwing: error) }
                else if let keyId { continuation.resume(returning: keyId) }
                else { continuation.resume(throwing: AppAttestationError.validationFailed) }
            }
        }
    }

    private func attest(keyId: String, challenge: Data) async throws -> Data {
        let hash = Data(SHA256.hash(data: challenge))
        return try await withCheckedThrowingContinuation { continuation in
            service.attestKey(keyId, clientDataHash: hash) { attestation, error in
                if let error { continuation.resume(throwing: error) }
                else if let attestation { continuation.resume(returning: attestation) }
                else { continuation.resume(throwing: AppAttestationError.validationFailed) }
            }
        }
    }

    private func generateAssertion(keyId: String, payload: Data) async throws -> Data {
        let hash = Data(SHA256.hash(data: payload))
        return try await withCheckedThrowingContinuation { continuation in
            service.generateAssertion(keyId, clientDataHash: hash) { assertion, error in
                if let error { continuation.resume(throwing: error) }
                else if let assertion { continuation.resume(returning: assertion) }
                else { continuation.resume(throwing: AppAttestationError.validationFailed) }
            }
        }
    }

    private var keychainQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "com.gustavogonzalez.fuelpilot",
            kSecAttrAccount as String: keychainAccount,
        ]
    }

    private func storedKey() -> String? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let keyId = String(data: data, encoding: .utf8) else { return nil }
        return keyId
    }

    private func storeKey(_ keyId: String) {
        let data = Data(keyId.utf8)
        let status = SecItemAdd((keychainQuery.merging([kSecValueData as String: data]) { _, new in new }) as CFDictionary, nil)
        if status == errSecDuplicateItem {
            SecItemUpdate(keychainQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
    }

    private func deleteStoredKey() {
        SecItemDelete(keychainQuery as CFDictionary)
    }
}
