import Testing
@testable import CameraPreviewCore

@Test func videoFrameBindingPolicyTreatsUnconfiguredGraphsAsCurrent() {
    #expect(VideoFrameBindingPolicy.isCurrent(
        isConfigured: false,
        consumerRequired: true,
        outputAttached: false,
        delegateMatches: false,
        callbackQueueMatches: false
    ))
}

@Test func videoFrameBindingPolicyRequiresTheExpectedOutputAndCallbacks() {
    #expect(VideoFrameBindingPolicy.isCurrent(
        isConfigured: true,
        consumerRequired: true,
        outputAttached: true,
        delegateMatches: true,
        callbackQueueMatches: true
    ))
    #expect(VideoFrameBindingPolicy.isCurrent(
        isConfigured: true,
        consumerRequired: false,
        outputAttached: false,
        delegateMatches: true,
        callbackQueueMatches: true
    ))

    let incompleteBindings = [
        (false, true, true),
        (true, false, true),
        (true, true, false)
    ]
    for (outputAttached, delegateMatches, callbackQueueMatches) in incompleteBindings {
        #expect(!VideoFrameBindingPolicy.isCurrent(
            isConfigured: true,
            consumerRequired: true,
            outputAttached: outputAttached,
            delegateMatches: delegateMatches,
            callbackQueueMatches: callbackQueueMatches
        ))
    }
}

@Test func videoFrameBindingPolicyRepairsUnexpectedDetachedOrAttachedState() {
    #expect(!VideoFrameBindingPolicy.isCurrent(
        isConfigured: true,
        consumerRequired: false,
        outputAttached: true,
        delegateMatches: true,
        callbackQueueMatches: true
    ))
}

@Test func videoFrameBindingPolicyRefreshesDepthOnlyWhenDemandOrStateExists() {
    #expect(!VideoFrameBindingPolicy.needsDepthRefresh(
        wantsDepth: false,
        outputAttached: false,
        delegatePresent: false,
        callbackQueuePresent: false
    ))

    let activeFacts = [
        (true, false, false, false),
        (false, true, false, false),
        (false, false, true, false),
        (false, false, false, true)
    ]
    for (wantsDepth, outputAttached, delegatePresent, callbackQueuePresent) in activeFacts {
        #expect(VideoFrameBindingPolicy.needsDepthRefresh(
            wantsDepth: wantsDepth,
            outputAttached: outputAttached,
            delegatePresent: delegatePresent,
            callbackQueuePresent: callbackQueuePresent
        ))
    }
}
