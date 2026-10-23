import Testing
@testable import MenuBarIconsCore

@Test func disablingAutoShowAllowsHidingOnExternalDisplay() {
    var policy = VisibilityPolicy(isConfigured: true)
    policy.updateDisplay(.notchless)
    #expect(!policy.isCollapsed)
    policy.setAutoShow(false)
    #expect(policy.isCollapsed)
    policy.toggle()
    #expect(!policy.isCollapsed)
    policy.toggle()
    #expect(policy.isCollapsed)
    policy.setAutoShow(true)
    #expect(!policy.isCollapsed)
}

@Test func disabledAutoShowStillFailsOpenOnUnknownScreen() {
    var policy = VisibilityPolicy(isConfigured: true)
    policy.setAutoShow(false)
    #expect(!policy.isCollapsed)
    policy.updateDisplay(.notchless)
    #expect(policy.isCollapsed)
    policy.updateDisplay(.unknown)
    #expect(!policy.isCollapsed)
}

@Test func firstLaunchRemainsVisibleUntilArranged() {
    var policy = VisibilityPolicy(isConfigured: false)
    policy.updateDisplay(.notched)
    #expect(!policy.isCollapsed)
    policy.toggle()
    #expect(!policy.isCollapsed)
    policy.setConfigured(true)
    #expect(policy.isCollapsed)
}

@Test func manualRevealSurvivesRepeatedNotifications() {
    var policy = VisibilityPolicy(isConfigured: true)
    policy.updateDisplay(.notched)
    #expect(policy.isCollapsed)
    policy.toggle()
    #expect(!policy.isCollapsed)
    policy.updateDisplay(.notched)
    #expect(!policy.isCollapsed)
    policy.toggle()
    #expect(policy.isCollapsed)
}

@Test func externalPrimaryDisablesHidingAndReturnRestoresIt() {
    var policy = VisibilityPolicy(isConfigured: true)
    policy.updateDisplay(.notched)
    policy.toggle()
    policy.updateDisplay(.notchless)
    #expect(!policy.isCollapsed)
    policy.toggle()
    #expect(!policy.isCollapsed)
    policy.updateDisplay(.notched)
    #expect(policy.isCollapsed)
}

@Test func unknownDisplayFailsOpen() {
    var policy = VisibilityPolicy(isConfigured: true)
    #expect(!policy.isCollapsed)
    policy.updateDisplay(.notched)
    policy.updateDisplay(.unknown)
    #expect(!policy.isCollapsed)
    policy.toggle()
    #expect(!policy.isCollapsed)
}

@Test func arrangingAlwaysRevealsAndFinishingRestoresPolicy() {
    var policy = VisibilityPolicy(isConfigured: true)
    policy.updateDisplay(.notched)
    policy.setConfigured(false)
    #expect(!policy.isCollapsed)
    policy.updateDisplay(.notchless)
    policy.updateDisplay(.notched)
    #expect(!policy.isCollapsed)
    policy.setConfigured(true)
    #expect(policy.isCollapsed)
}
