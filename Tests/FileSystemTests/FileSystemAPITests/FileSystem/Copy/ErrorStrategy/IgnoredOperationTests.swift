import Testing
import SwiftFileSystem



extension FileSystemAPITests.CopyTests {

    /// The sets of steps whose failures the built-in strategies can be given to ignore, and how those
    /// strategies answer a failure of a step in the set and of any other step.
    @Suite("Ignored operations")
    struct IgnoredOperationTests {

        typealias ItemOperation = RecursiveCopyResult.ItemOperation
        typealias ItemOperationSet = RecursiveCopyResult.ItemOperationSet

    }

}



extension FileSystemAPITests.CopyTests.IgnoredOperationTests {

    // `ItemOperation` is not `CaseIterable`: a new operation must be added here, and to the tables of
    // the two tests below that name every operation.
    private static let operations = [
        .getSrcMetadata,
        .copyContents,
        .copyMetadata,
        .copyTimes,
        .copyPermissions,
        .copyOwnership,
        .copyAttributes,
        .copyExtendedAttributes,
        .copyDarwinACL,
        .copyAlternateDataStreams,
        .releaseResources,
    ] as [ItemOperation]


    @Test(arguments: operations, operations)
    func `A set made from one step holds that step alone`(member: ItemOperation, probe: ItemOperation) {

        #expect(ItemOperationSet(member).contains(probe) == (member == probe))

    }


    @Test(arguments: [
        (.getSrcMetadata, .getSrcMetadata),
        (.copyContents, .copyContents),
        (.copyMetadata, .copyMetadata),
        (.copyTimes, .copyTimes),
        (.copyPermissions, .copyPermissions),
        (.copyOwnership, .copyOwnership),
        (.copyAttributes, .copyAttributes),
        (.copyExtendedAttributes, .copyExtendedAttributes),
        (.copyDarwinACL, .copyDarwinACL),
        (.copyAlternateDataStreams, .copyAlternateDataStreams),
        (.releaseResources, .releaseResources),
    ] as [(ItemOperation, ItemOperationSet)])
    func `A set made from a step equals the set of the same name`(
        operation: ItemOperation,
        namedSet: ItemOperationSet
    ) {

        #expect(ItemOperationSet(operation) == namedSet)

    }


    @Test(arguments: [
        (.getSrcMetadata, false),
        (.copyContents, false),
        (.copyMetadata, true),
        (.copyTimes, true),
        (.copyPermissions, true),
        (.copyOwnership, true),
        (.copyAttributes, true),
        (.copyExtendedAttributes, true),
        (.copyDarwinACL, true),
        (.copyAlternateDataStreams, false),
        (.releaseResources, false),
    ] as [(ItemOperation, Bool)])
    func `The metadata set holds exactly the metadata steps`(
        operation: ItemOperation,
        isMetadata: Bool
    ) {

        #expect(ItemOperationSet.metadata.contains(operation) == isMetadata)

    }


    @Test(arguments: [
        (.copyTimes, true),
        (.copyOwnership, true),
        (.getSrcMetadata, false),
        (.copyContents, false),
        (.copyPermissions, false),
        (.releaseResources, false),
    ] as [(ItemOperation, Bool)])
    func `Abort on error ignoring some steps neither collects nor aborts at their failures, and collects and aborts at the others`(
        operation: ItemOperation,
        isIgnored: Bool
    ) {

        let strategy = FileOperationOptions.RecursiveCopyAbortOnErrorStrategy.abortOnError(
            ignoringErrorsOf: [.copyTimes, .copyOwnership]
        )

        let decision = strategy.handleError(
            .init(itemRelativePath: "", operation: operation, kind: .permissionDenied)
        )

        #expect(decision.collectError == !isIgnored)
        #expect(decision.abort == !isIgnored)

    }


    @Test(arguments: [
        (.copyTimes, true),
        (.copyOwnership, true),
        (.getSrcMetadata, false),
        (.copyContents, false),
        (.copyPermissions, false),
        (.releaseResources, false),
    ] as [(ItemOperation, Bool)])
    func `Collect and throw ignoring some steps neither collects nor aborts at their failures, and collects the others without aborting`(
        operation: ItemOperation,
        isIgnored: Bool
    ) {

        let strategy = FileOperationOptions.RecursiveCopyCollectAndThrowStrategy.collectAndThrow(
            ignoringErrorsOf: [.copyTimes, .copyOwnership]
        )

        let decision = strategy.handleError(
            .init(itemRelativePath: "", operation: operation, kind: .permissionDenied)
        )

        #expect(decision.collectError == !isIgnored)
        #expect(decision.abort == false)

    }


    @Test(arguments: [
        (.copyTimes, true),
        (.copyOwnership, true),
        (.getSrcMetadata, false),
        (.copyContents, false),
        (.copyPermissions, false),
        (.releaseResources, false),
    ] as [(ItemOperation, Bool)])
    func `Collect and return ignoring some steps neither collects nor aborts at their failures, and collects the others without aborting`(
        operation: ItemOperation,
        isIgnored: Bool
    ) {

        let strategy = FileOperationOptions.RecursiveCopyCollectAndReturnStrategy.collectAndReturn(
            ignoringErrorsOf: [.copyTimes, .copyOwnership]
        )

        let decision = strategy.handleError(
            .init(itemRelativePath: "", operation: operation, kind: .permissionDenied)
        )

        #expect(decision.collectError == !isIgnored)
        #expect(decision.abort == false)

    }

}
