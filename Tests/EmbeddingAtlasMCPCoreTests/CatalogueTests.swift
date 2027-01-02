import Foundation
import Testing

@testable import EmbeddingAtlasMCPCore

@Suite("Catalogue")
struct CatalogueTests {

    @Test("No property declares a union type")
    func noUnionTypesInSchemas() {
        for tool in ToolCatalog.all() {
            guard case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"]
            else { continue }
            for (property, definition) in properties {
                guard case .object(let fields) = definition else { continue }
                if case .array = fields["type"] {
                    Issue.record("\(tool.name).\(property) declares a union type")
                }
            }
        }
    }

    @Test("Every tool is prefixed atlas_ and declares the hints and the effect that are true of it")
    func namesAndAnnotations() {
        for tool in ToolCatalog.all() {
            #expect(tool.name.hasPrefix("atlas_"))
            #expect(tool.annotations.openWorldHint == false, "\(tool.name)")
            #expect(tool.annotations.idempotentHint != nil, "\(tool.name)")
            #expect(tool.annotations.destructiveHint != nil, "\(tool.name)")
            #expect(tool.annotations.readOnlyHint == (tool.effect == .read), "\(tool.name)")
        }
        for tool in [ToolCatalog.status, ToolCatalog.tools, ToolCatalog.call] {
            #expect(tool.effect == .read)
            #expect(tool.annotations.destructiveHint == false)
            #expect(tool.annotations.idempotentHint == true)
        }
        #expect(ToolCatalog.update.effect == .update)
        #expect(ToolCatalog.update.annotations.destructiveHint == true)
        #expect(ToolCatalog.update.annotations.idempotentHint == false)
        #expect(ToolCatalog.update.unconfirmedBecause?.isEmpty == false)
        #expect(ToolCatalog.delete.effect == .delete)
        #expect(ToolCatalog.delete.annotations.destructiveHint == true)
        #expect(ToolCatalog.delete.unconfirmedBecause == nil)
    }

    @Test("Removing needs the object's name and a confirmation, in the schema itself")
    func deletionRequiresNameAndConfirmation() {
        let required = ToolCatalog.delete.inputSchema.objectValue?["required"]?.arrayValue?.compactMap(\.stringValue)
        #expect(Set(required ?? []) == ["tool", "expected_name", "confirm"])
    }

    @Test("Every tool takes a port and closes its schema to other arguments")
    func onlyAPort() {
        for tool in ToolCatalog.all() {
            guard case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"]
            else {
                Issue.record("\(tool.name) has no properties")
                continue
            }
            #expect(properties["port"] != nil, "\(tool.name) has no port")
            #expect(schema["additionalProperties"] == .bool(false))
        }
    }
}
