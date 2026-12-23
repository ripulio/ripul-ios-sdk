import Foundation
import RipulCmsCore

/// Site-owned deterministic JavaScript calculation function (`CmsFunction` in
/// `packages/shared-types/src/cmsFunctions.ts`), executed in an isolated
/// QuickJS sandbox when a form expression calls `fn.<slug>(...)`.
public struct CmsFunctionInputDef: Codable, Equatable {
    public var name: String
    /// `'number' | 'string' | 'boolean' | 'json'`
    public var type: String
    public var description: String?

    public init(name: String, type: String, description: String? = nil) {
        self.name = name
        self.type = type
        self.description = description
    }
}

public struct CmsFunctionTestDef: Codable, Equatable {
    public var name: String
    public var input: [String: CmsJSON]
    public var expect: CmsJSON

    public init(name: String, input: [String: CmsJSON], expect: CmsJSON) {
        self.name = name
        self.input = input
        self.expect = expect
    }
}

public struct CmsFunctionDef: Codable, Equatable {
    public var id: String
    public var slug: String
    public var name: String
    public var description: String?
    public var inputs: [CmsFunctionInputDef]
    /// `'number' | 'string' | 'boolean'`
    public var resultType: String
    public var code: String
    public var tests: [CmsFunctionTestDef]?

    public init(
        id: String,
        slug: String,
        name: String,
        description: String? = nil,
        inputs: [CmsFunctionInputDef],
        resultType: String,
        code: String,
        tests: [CmsFunctionTestDef]? = nil
    ) {
        self.id = id
        self.slug = slug
        self.name = name
        self.description = description
        self.inputs = inputs
        self.resultType = resultType
        self.code = code
        self.tests = tests
    }
}
