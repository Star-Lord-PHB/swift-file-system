#if canImport(WinSDK)

import Testing
import SwiftFileSystem
import PlatformCLib


private typealias Request = FileOperationOptions.WindowsSecurityInfoUpdateRequest
private typealias Flags = FileOperationOptions.WindowsSecurityInfoFlags

/// One entry of every kind a SACL may hold, including the process trust label, which no member of
/// the request writes.
private let mixedSaclSddl = "S:(AU;SA;FA;;;WD)(ML;;NW;;;HI)(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"
    + "(SP;;;;;S-1-17-1)(TL;;0x20003;;;S-1-19-512-8192)(FL;;0x81;;;WD;(Member_of {SID(BA)}))"
private let auditSddl = "(AU;SA;FA;;;WD)"
private let attributeSddl = "(RA;;;;;WD;(\"Project\",TS,0,\"Windows\"))"
private let scopeSddl = "(SP;;;;;S-1-17-1)"
private let accessFilterSddl = "(FL;;0x81;;;WD;(Member_of {SID(BA)}))"



extension FileSystemAPITests.MetadataTests {

    /// Value-level tests of how an update request becomes the arguments of `SetSecurityInfo`; the
    /// requests are never sent, so the audit entries and SACL protection need no privilege here.
    @Suite("Windows security request lowering")
    struct WindowsSecurityRequestLoweringTests {

        typealias Support = FileSystemAPITests.Support


        enum Shape: String, CaseIterable {
            case empty
            case owner
            case group
            case daclReplace
            case daclProtect
            case daclUnprotect
            case daclNull
            case auditReplace
            case auditProtect
            case auditUnprotect
            case auditRemoveAll
            case auditRemoveAllProtect
            case labelSet
            case labelRemove
            case attributesReplace
            case attributesRemoveAll
            case scopeReplace
            case scopeRemoveAll
            case accessFiltersReplace
            case accessFiltersRemoveAll


            /// Provides the request of this shape to the closure. An ACL or identity in the request is
            /// a placeholder, as these requests are only lowered to tell their flags and SACL apart.
            fileprivate func withRequest<R>(_ body: (Request) -> R) -> R {
                let identity = PlatformIdentity(rawId: .everyone, platformKind: .wellknownGroup)
                let acl = WindowsRawAcl()
                let request = switch self {
                    case .empty:                    Request()
                    case .owner:                    Request(owner: identity)
                    case .group:                    Request(group: identity)
                    case .daclReplace:              Request(dacl: .replace(acl))
                    case .daclProtect:              Request(dacl: .replace(acl, protection: .protected))
                    case .daclUnprotect:
                        Request(dacl: .replace(acl, protection: .unprotected))
                    case .daclNull:                 Request(dacl: .null)
                    case .auditReplace:             Request(auditEntries: .replace(acl))
                    case .auditProtect:
                        Request(auditEntries: .replace(acl, protection: .protected))
                    case .auditUnprotect:
                        Request(auditEntries: .replace(acl, protection: .unprotected))
                    case .auditRemoveAll:           Request(auditEntries: .removeAll)
                    case .auditRemoveAllProtect:
                        Request(auditEntries: .removeAll(protection: .protected))
                    case .labelSet:                 Request(mandatoryLabel: .set(.init(level: .low)))
                    case .labelRemove:              Request(mandatoryLabel: .remove)
                    case .attributesReplace:        Request(resourceAttributes: .replace(acl))
                    case .attributesRemoveAll:      Request(resourceAttributes: .removeAll)
                    case .scopeReplace:             Request(scopedPolicyId: .replace(acl))
                    case .scopeRemoveAll:           Request(scopedPolicyId: .removeAll)
                    case .accessFiltersReplace:     Request(accessFilters: .replace(acl))
                    case .accessFiltersRemoveAll:   Request(accessFilters: .removeAll)
                }
                return body(request)
            }
        }


        /// Which members receive the mixed SACL.
        enum SaclTarget: String, CaseIterable {
            case auditEntries
            case resourceAttributes
            case scopedPolicyId
            case accessFilters
            case allKinds
            case allKindsWithLabel
        }

    }

}



extension FileSystemAPITests.MetadataTests.WindowsSecurityRequestLoweringTests {

    private func sortedAces(_ acl: Support.WindowsAclSnapshot) -> [Support.WindowsAceSnapshot] {
        acl.aces.sorted { $0.bytes.lexicographicallyPrecedes($1.bytes) }
    }


    /// The SACL the request lowers to, or `nil` when it passes none.
    private func loweredSacl(
        of request: Request,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> Support.WindowsAclSnapshot? {
        try request.withSetSecurityInfoArguments {
            _, _, sacl, _, _ throws -> Support.WindowsAclSnapshot? in
            guard let sacl else { return nil }
            return try Support.parseWindowsRawAcl(sacl.detach(), sourceLocation: sourceLocation)
        }
    }


    @Test(
        arguments: [
            (.empty, []),
            (.owner, .owner),
            (.group, .group),
            (.daclReplace, .dacl),
            (.daclProtect, [.dacl, .protectedDacl]),
            (.daclUnprotect, [.dacl, .unprotectedDacl]),
            (.daclNull, .dacl),
            (.auditReplace, .auditEntries),
            (.auditProtect, [.auditEntries, .protectedSacl]),
            (.auditUnprotect, [.auditEntries, .unprotectedSacl]),
            (.auditRemoveAll, .auditEntries),
            (.auditRemoveAllProtect, [.auditEntries, .protectedSacl]),
            (.labelSet, .mandatoryLabel),
            (.labelRemove, .mandatoryLabel),
            (.attributesReplace, .resourceAttributes),
            (.attributesRemoveAll, .resourceAttributes),
            (.scopeReplace, .scopedPolicyId),
            (.scopeRemoveAll, .scopedPolicyId),
            (.accessFiltersReplace, .accessFilters),
            (.accessFiltersRemoveAll, .accessFilters)
        ] as [(Shape, Flags)]
    )
    func `Lowering flags the updated members and the protection`(
        _ shape: Shape,
        _ expected: FileOperationOptions.WindowsSecurityInfoFlags
    ) {

        let flags = shape.withRequest { request in
            request.withSetSecurityInfoArguments { flags, _, _, _, _ in flags }
        }

        #expect(flags == expected)

    }


    @Test
    func `Lowering passes the replacement DACL and the identities through`() throws {

        let owner = try Support.currentUserIdentity()
        let group = PlatformIdentity(rawId: .everyone, platformKind: .wellknownGroup)
        let dacl = WindowsRawAcl(entries: [.init(permission: .readData, trustee: .everyone)])
        let expectedDacl = try Support.parseWindowsRawAcl(dacl)

        let request = Request(owner: owner, group: group, dacl: .replace(dacl))
        let (loweredDacl, ownerString, groupString) = try request.withSetSecurityInfoArguments {
            _, dacl, _, owner, group throws -> (Support.WindowsAclSnapshot?, String?, String?) in
            guard let dacl else { return (nil, owner?.string, group?.string) }
            return (try Support.parseWindowsRawAcl(dacl.detach()), owner?.string, group?.string)
        }

        Support.expectWindowsAcl(try #require(loweredDacl), matches: expectedDacl)
        #expect(ownerString == owner.rawId.string)
        #expect(groupString == group.rawId.string)

    }


    @Test(arguments: [.empty, .daclNull] as [Shape])
    func `Lowering passes no DACL for a null DACL or an unchanged one`(_ shape: Shape) {

        let hasNoDacl = shape.withRequest { request in
            request.withSetSecurityInfoArguments { _, dacl, _, _, _ in dacl == nil }
        }

        #expect(hasNoDacl)

    }


    @Test(arguments: [
        (.auditEntries, "S:\(auditSddl)"),
        (.resourceAttributes, "S:\(attributeSddl)"),
        (.scopedPolicyId, "S:\(scopeSddl)"),
        (.accessFilters, "S:\(accessFilterSddl)"),
        (.allKinds, "S:\(auditSddl)\(attributeSddl)\(scopeSddl)\(accessFilterSddl)"),
        (.allKindsWithLabel, "S:\(auditSddl)(ML;;NW;;;LW)\(attributeSddl)\(scopeSddl)\(accessFilterSddl)")
    ] as [(SaclTarget, String)])
    func `Lowering merges only the entries of the updated kinds into the SACL`(
        _ target: SaclTarget,
        _ expectedSddl: String
    ) throws {

        let mixed = try Support.makeWindowsSacl(fromSddl: mixedSaclSddl)
        let request = switch target {
            case .auditEntries:         Request(auditEntries: .replace(mixed))
            case .resourceAttributes:   Request(resourceAttributes: .replace(mixed))
            case .scopedPolicyId:       Request(scopedPolicyId: .replace(mixed))
            case .accessFilters:        Request(accessFilters: .replace(mixed))
            case .allKinds:
                Request(
                    auditEntries: .replace(mixed),
                    resourceAttributes: .replace(mixed),
                    scopedPolicyId: .replace(mixed),
                    accessFilters: .replace(mixed)
                )
            case .allKindsWithLabel:
                Request(
                    auditEntries: .replace(mixed),
                    mandatoryLabel: .set(.init(level: .low)),
                    resourceAttributes: .replace(mixed),
                    scopedPolicyId: .replace(mixed),
                    accessFilters: .replace(mixed)
                )
        }

        let actual = try #require(try loweredSacl(of: request))
        let expected = try Support.windowsSaclSnapshot(fromSddl: expectedSddl)
        #expect(sortedAces(actual) == sortedAces(expected))

    }


    @Test(
        arguments: [
            .auditRemoveAll,
            .labelRemove,
            .attributesRemoveAll,
            .scopeRemoveAll,
            .accessFiltersRemoveAll
        ] as [Shape]
    )
    func `Lowering removes the entries of a kind with an empty SACL, not a NULL one`(_ shape: Shape) {

        let aceCount = shape.withRequest { request in
            request.withSetSecurityInfoArguments { _, _, sacl, _, _ in sacl?.aceCount }
        }

        #expect(aceCount == 0)

    }


    @Test(arguments: [.empty, .owner, .group, .daclReplace, .daclNull] as [Shape])
    func `Lowering passes no SACL when no kind of SACL entries changes`(_ shape: Shape) {

        let hasNoSacl = shape.withRequest { request in
            request.withSetSecurityInfoArguments { _, _, sacl, _, _ in sacl == nil }
        }

        #expect(hasNoSacl)

    }


    @Test
    func `Lowering writes a set label as the item's own label`() throws {

        let label = WindowsMandatoryLabel(
            level: .medium,
            policy: [.noWriteUp, .noReadUp],
            inheritance: [.objectInherit, .containerInherit, .inherited]
        )
        let expected = try Support.makeNativeWindowsLabelAcl(
            level: label.level.rawValue,
            policy: label.policy.rawValue,
            flags: DWORD(OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE)
        )

        let sacl = try loweredSacl(of: Request(mandatoryLabel: .set(label)))

        Support.expectWindowsAcl(try #require(sacl), matches: expected)

    }

}

#endif
