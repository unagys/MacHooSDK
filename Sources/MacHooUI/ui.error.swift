import Foundation

// MARK: - Validation Errors

/// Represents validation failures raised when a declarative `MacHooViewNode` tree or `MacHooNodePatch`
/// violates structural, numeric, identifier, or payload size limits.
public enum MacHooUIValidationError: Error, Sendable, Equatable, LocalizedError {

    // MARK: - Cases

    /// Indicates that a declarative UI node, token, or patch batch failed validation.
    ///
    /// - Parameter reason: Human-readable explanation of the violated invariant.
    case invalidPayload(reason: String)

    // MARK: - LocalizedError

    /// Returns a human-readable description of the validation failure.
    public var errorDescription: String? {

        // Foundation's LocalizedError insists on an Optional even when every case carries a message;
        // returning nil here silently degrades to NSError's completely useless domain/code gibberish.
        switch self {

        case .invalidPayload(let reason):
            return reason

        }

    }

}
