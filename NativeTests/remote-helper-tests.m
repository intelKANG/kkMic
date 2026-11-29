#import <Foundation/Foundation.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>

#define KKMIC_HELPER_TESTING 1
#import "ChromecastVoiceRemoteHelper.m"

static void SpinRunLoop(NSTimeInterval seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while ([deadline timeIntervalSinceNow] > 0) {
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                     beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
        }
    }
}

static NSData *BytesData(const uint8_t *bytes, NSUInteger length) {
    return [NSData dataWithBytes:bytes length:length];
}

static NSUInteger CountEventsOfType(NSArray<NSDictionary *> *events, NSString *type) {
    NSUInteger count = 0;
    for (NSDictionary *event in events) {
        if ([event[@"type"] isEqualToString:type]) count++;
    }
    return count;
}

static NSDictionary *LastEventOfType(NSArray<NSDictionary *> *events, NSString *type) {
    for (NSDictionary *event in events.reverseObjectEnumerator) {
        if ([event[@"type"] isEqualToString:type]) return event;
    }
    return nil;
}

static NSUInteger CountCommandsStartingWith(NSArray<NSData *> *commands, uint8_t opcode) {
    NSUInteger count = 0;
    for (NSData *cmd in commands) {
        if (cmd.length >= 1 && ((const uint8_t *)cmd.bytes)[0] == opcode) count++;
    }
    return count;
}

static RemoteHelper *MakeTestHelper(NSMutableArray<NSDictionary *> **outEvents,
                                    NSMutableArray<NSData *> **outCommands) {
    NSMutableArray<NSDictionary *> *events = [NSMutableArray array];
    NSMutableArray<NSData *> *commands = [NSMutableArray array];
    RemoteHelper *helper = [[RemoteHelper alloc] initForTesting];
    helper.testATVVReady = YES;
    helper.onEmit = ^(NSString *type, NSDictionary *payload) {
        [events addObject:payload];
    };
    helper.onWriteCommand = ^(NSData *data) {
        [commands addObject:[data copy]];
    };
    if (outEvents) *outEvents = events;
    if (outCommands) *outCommands = commands;
    return helper;
}

// (a) 0x00 AUDIO_STOP arriving BEFORE ensure_capture honors the 60ms settle window
// and reopens once the remaining settle delay elapses.
static void TestAudioStopBeforeEnsureCaptureSettleReopen(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    NSMutableArray<NSData *> *commands = nil;
    RemoteHelper *helper = MakeTestHelper(&events, &commands);
    assert(fabs(helper.reopenDelaySeconds - 0.060) < 1e-6);
    assert(fabs(helper.micOpenWatchdogIntervalSeconds - 0.350) < 1e-6);

    const uint8_t audioStart[] = {0x04, 0x03, 0x02, 0x01};
    const uint8_t audioStop[] = {0x00, 0x02};
    [helper handleControl:BytesData(audioStart, sizeof(audioStart))];
    [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
    assert(!helper.keepCaptureOpen);
    assert(CountEventsOfType(events, @"voice_press") == 1);
    assert(CountEventsOfType(events, @"voice_release") == 1);
    assert(CountCommandsStartingWith(commands, 0x0C) == 0);

    // Swift sends ensure_capture a few ms after 0x00 arrived.
    [helper handleCommand:@{@"type": @"ensure_capture"}];
    assert(helper.keepCaptureOpen);
    assert(helper.reopenTimer != nil);
    // Must NOT have sent 0x0C synchronously at 0ms while inside the 60ms settle window.
    assert(CountCommandsStartingWith(commands, 0x0C) == 0);

    SpinRunLoop(0.085);
    assert(helper.reopenTimer == nil);
    assert(CountCommandsStartingWith(commands, 0x0C) == 1);
    assert(CountEventsOfType(events, @"mic_open_requested") == 1);
    assert(helper.micOpenWatchdogTimer != nil);
    [helper cancelMicrophoneOpenTimers];
}

// (b) 0x00 AUDIO_STOP while keepCaptureOpen == YES delays MIC_OPEN reopen by 60ms.
static void TestAudioStopWhileKeepCaptureOpenDelayedReopen(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    NSMutableArray<NSData *> *commands = nil;
    RemoteHelper *helper = MakeTestHelper(&events, &commands);

    [helper handleCommand:@{@"type": @"ensure_capture"}];
    assert(CountCommandsStartingWith(commands, 0x0C) == 1);
    [commands removeAllObjects];
    [events removeAllObjects];

    const uint8_t audioStart[] = {0x04, 0x03, 0x02, 0x04};
    const uint8_t audioStop[] = {0x00, 0x01};
    [helper handleControl:BytesData(audioStart, sizeof(audioStart))];
    [helper handleControl:BytesData(audioStop, sizeof(audioStop))];

    assert(CountEventsOfType(events, @"audio_reopen_requested") == 1);
    assert(helper.reopenTimer != nil);
    assert(CountCommandsStartingWith(commands, 0x0C) == 0);

    // At 20ms (< 60ms), still settling — must not have reopened yet.
    SpinRunLoop(0.020);
    assert(CountCommandsStartingWith(commands, 0x0C) == 0);

    // Past 60ms total, reopen fires and arms watchdog.
    SpinRunLoop(0.065);
    assert(CountCommandsStartingWith(commands, 0x0C) == 1);
    assert(CountEventsOfType(events, @"mic_open_requested") == 1);
    assert(helper.micOpenWatchdogTimer != nil);
    [helper cancelMicrophoneOpenTimers];
}

// (c) Watchdog retries openMicrophone up to 4 times (including stalled 0x04 with 0 frames
// and transient 0x0C busy errors) and then fails fast with mic_open_error + 0x0D.
static void TestWatchdogRetriesAndFailsFast(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    NSMutableArray<NSData *> *commands = nil;
    RemoteHelper *helper = MakeTestHelper(&events, &commands);
    helper.micOpenWatchdogIntervalSeconds = 0.045;

    [helper handleCommand:@{@"type": @"ensure_capture"}];
    assert(CountCommandsStartingWith(commands, 0x0C) == 1);

    // Simulate stalled 0x04 stream (isStreaming = YES, 0 audio frames) + transient 0x0C rejection.
    const uint8_t stalledStart[] = {0x04, 0x00, 0x02, 0x09};
    [helper handleControl:BytesData(stalledStart, sizeof(stalledStart))];
    assert(helper.isStreaming);

    // Wait for retry #1 (~45ms): must force isStreaming = NO and send 2nd 0x0C.
    SpinRunLoop(0.060);
    assert(CountCommandsStartingWith(commands, 0x0C) == 2);
    assert(CountEventsOfType(events, @"mic_open_retry") == 1);
    assert(CountEventsOfType(events, @"mic_open_error") == 0);

    // Inject transient ATVV 0x0C busy error on retry #1: must NOT fail yet while retries < 4.
    const uint8_t busyError[] = {0x0C, 0x0F, 0x01};
    [helper handleControl:BytesData(busyError, sizeof(busyError))];
    assert(CountEventsOfType(events, @"mic_open_retry_scheduled") == 1);
    assert(CountEventsOfType(events, @"mic_open_error") == 0);
    assert(helper.keepCaptureOpen);

    // Let remaining retries #2, #3, #4 + final exhaustion run (~4 * 45ms = 180ms).
    SpinRunLoop(0.240);
    assert(CountCommandsStartingWith(commands, 0x0C) == 5); // 1 initial + 4 retries
    assert(CountEventsOfType(events, @"mic_open_retry") == 4);
    assert(CountCommandsStartingWith(commands, 0x0D) == 1);
    assert(CountEventsOfType(events, @"mic_open_error") == 1);
    NSDictionary *err = LastEventOfType(events, @"mic_open_error");
    assert([err[@"code"] unsignedIntegerValue] == 0);
    assert(!helper.keepCaptureOpen);
    assert(helper.reopenTimer == nil);
    assert(helper.micOpenWatchdogTimer == nil);
}

// (d) Emitting a real audio_frame cancels micOpenWatchdogTimer; un-authorized probe frames do not.
static void TestAudioFrameCancelsWatchdog(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    NSMutableArray<NSData *> *commands = nil;
    RemoteHelper *helper = MakeTestHelper(&events, &commands);
    helper.micOpenWatchdogIntervalSeconds = 0.045;

    const uint8_t audioStart[] = {0x04, 0x03, 0x02, 0x05};
    const uint8_t adpcmPayload[] = {0x12, 0x34, 0x56, 0x78};

    // Frame arriving before ensure_capture must NOT emit audio_frame or count as emitted.
    [helper handleControl:BytesData(audioStart, sizeof(audioStart))];
    [helper decodeAudio:BytesData(adpcmPayload, sizeof(adpcmPayload))];
    assert(helper.audioFrameCount == 1);
    assert(helper.emittedAudioFrameCount == 0);
    assert(CountEventsOfType(events, @"audio_frame") == 0);

    // Authorize capture: watchdog arms because emittedAudioFrameCount is still 0.
    [helper handleCommand:@{@"type": @"ensure_capture"}];
    assert(helper.micOpenWatchdogTimer != nil);

    // Next real frame emits audio_frame and cancels watchdog.
    [helper decodeAudio:BytesData(adpcmPayload, sizeof(adpcmPayload))];
    assert(helper.emittedAudioFrameCount == 1);
    assert(CountEventsOfType(events, @"audio_frame") == 1);
    assert(helper.micOpenWatchdogTimer == nil);
    assert(helper.micOpenRetryCount == 0);

    [commands removeAllObjects];
    SpinRunLoop(0.120);
    assert(CountCommandsStartingWith(commands, 0x0C) == 0);
    assert(CountEventsOfType(events, @"mic_open_error") == 0);
    [helper handleCommand:@{@"type": @"stop_capture"}];
}

// (e) stop_capture, resetATVVState, and shutdown strictly cancel reopenTimer & micOpenWatchdogTimer.
static void TestTimerInvalidationOnStopResetAndShutdown(void) {
    // 1. stop_capture cancels pending 60ms reopenTimer & watchdog
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.micOpenWatchdogIntervalSeconds = 0.045;

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        const uint8_t audioStart[] = {0x04, 0x03, 0x02, 0x01};
        const uint8_t audioStop[] = {0x00, 0x00};
        [helper handleControl:BytesData(audioStart, sizeof(audioStart))];
        [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
        assert(helper.reopenTimer != nil);

        [commands removeAllObjects];
        [helper handleCommand:@{@"type": @"stop_capture"}];
        assert(helper.reopenTimer == nil);
        assert(helper.micOpenWatchdogTimer == nil);
        assert(CountCommandsStartingWith(commands, 0x0D) == 1);

        SpinRunLoop(0.100);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
    }

    // 2. resetATVVState (ble_disconnected path) cancels both timers
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.micOpenWatchdogIntervalSeconds = 0.045;

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        assert(helper.micOpenWatchdogTimer != nil);
        const uint8_t audioStop[] = {0x00, 0x00};
        [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
        assert(helper.reopenTimer != nil);

        [commands removeAllObjects];
        [helper resetATVVState];
        assert(helper.reopenTimer == nil);
        assert(helper.micOpenWatchdogTimer == nil);
        assert(helper.emittedAudioFrameCount == 0);
        assert(helper.lastAudioStopUptime == 0);
        helper.testATVVReady = YES; // Even if reconnected immediately, old timers must stay dead.

        SpinRunLoop(0.100);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
    }

    // 3. shutdown cancels both timers and never reopens
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.micOpenWatchdogIntervalSeconds = 0.045;

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        const uint8_t audioStop[] = {0x00, 0x00};
        [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
        assert(helper.reopenTimer != nil);

        [commands removeAllObjects];
        [helper shutdown];
        assert(helper.reopenTimer == nil);
        assert(helper.micOpenWatchdogTimer == nil);
        assert(CountEventsOfType(events, @"helper_stopped") == 1);

        SpinRunLoop(0.120);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
    }
}

// (f) 0x08 START_SEARCH -> 0x04 AUDIO_START (reason=0x00 or 0x03) emits voice_press once.
static void TestStartSearchToAudioStartVoicePressContract(void) {
    // 0x08 followed by 0x04 (reason=0x00)
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);

        const uint8_t startSearch[] = {0x08};
        const uint8_t audioStartReason0[] = {0x04, 0x00, 0x02, 0x01};
        const uint8_t audioStop[] = {0x00, 0x02};

        [helper handleControl:BytesData(startSearch, sizeof(startSearch))];
        assert(CountEventsOfType(events, @"start_search") == 1);
        assert(CountEventsOfType(events, @"voice_press") == 1);
        assert([LastEventOfType(events, @"voice_press")[@"reason"] intValue] == 0x08);

        [helper handleControl:BytesData(audioStartReason0, sizeof(audioStartReason0))];
        assert(CountEventsOfType(events, @"voice_press") == 1);
        assert(CountEventsOfType(events, @"audio_start") == 1);

        [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
        assert(CountEventsOfType(events, @"voice_release") == 1);
        [helper cancelMicrophoneOpenTimers];
    }

    // 0x08 followed by 0x04 (reason=0x03) must NOT double-emit voice_press
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);

        const uint8_t startSearch[] = {0x08};
        const uint8_t audioStartReason3[] = {0x04, 0x03, 0x02, 0x01};
        const uint8_t audioStop[] = {0x00, 0x00};

        [helper handleControl:BytesData(startSearch, sizeof(startSearch))];
        [helper handleControl:BytesData(audioStartReason3, sizeof(audioStartReason3))];
        assert(CountEventsOfType(events, @"voice_press") == 1);

        [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
        assert(CountEventsOfType(events, @"voice_release") == 1);
        [helper cancelMicrophoneOpenTimers];
    }
}

// (g) Wedged 0x04 -> 0x00 zero-frame loop fails fast after 4 retries instead of looping forever.
static void TestZeroFrameStartStopLoopFailsAfterRetries(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    NSMutableArray<NSData *> *commands = nil;
    RemoteHelper *helper = MakeTestHelper(&events, &commands);
    helper.reopenDelaySeconds = 0.015;
    helper.micOpenWatchdogIntervalSeconds = 0.250;

    const uint8_t initialPressStart[] = {0x04, 0x03, 0x02, 0x01};
    const uint8_t audioStop[] = {0x00, 0x04};
    const uint8_t reopenStart[] = {0x04, 0x00, 0x02, 0x02};

    [helper handleControl:BytesData(initialPressStart, sizeof(initialPressStart))];
    [helper handleCommand:@{@"type": @"ensure_capture"}];
    // Physical release (wasVoiceButtonPressed == YES): resets retry count to 0 and schedules reopen.
    [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
    assert(helper.micOpenRetryCount == 0);

    for (NSUInteger retry = 1; retry <= 4; retry++) {
        SpinRunLoop(0.025);
        [helper handleControl:BytesData(reopenStart, sizeof(reopenStart))];
        [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
        assert(helper.micOpenRetryCount == retry);
        assert(helper.keepCaptureOpen);
        assert(CountEventsOfType(events, @"mic_open_error") == 0);
    }

    // 4th retry fires, starts with 0 frames, and stops again -> exceeds 4 retries and fails fast.
    SpinRunLoop(0.025);
    [helper handleControl:BytesData(reopenStart, sizeof(reopenStart))];
    [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
    assert(!helper.keepCaptureOpen);
    assert(CountEventsOfType(events, @"mic_open_error") == 1);
    assert(CountCommandsStartingWith(commands, 0x0D) == 1);
}

// (h) Cold-start HID button "09" kicks off immediate 15s BLE discovery even when discoveryTimer is active,
// and HID release never emits voice_release.
static void TestColdStartHIDButtonImmediateDiscovery(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    NSMutableArray<NSData *> *commands = nil;
    RemoteHelper *helper = MakeTestHelper(&events, &commands);
    helper.testBluetoothPoweredOn = YES;

    [helper startDiscoveryWindowWithDuration:6.0];
    assert(helper.discoveryTimer != nil);
    assert(helper.testDiscoveryWindowStartCount == 1);

    const uint8_t reportDown09[] = {0x01, 0x09};
    const uint8_t reportUp[] = {0x01, 0x00};
    [helper handleReportID:0x01 data:BytesData(reportDown09, sizeof(reportDown09))];
    assert(CountEventsOfType(events, @"button_down") == 1);
    assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"09"]);
    assert(helper.testDiscoveryWindowStartCount == 2);
    assert(fabs(helper.testLastDiscoveryWindowDuration - 15.0) < 1e-6);

    [helper handleReportID:0x01 data:BytesData(reportUp, sizeof(reportUp))];
    assert(CountEventsOfType(events, @"button_up") == 1);
    assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"09"]);
    assert(CountEventsOfType(events, @"voice_release") == 0);
    assert(helper.testDiscoveryWindowStartCount == 2);

    [helper stopDiscoveryTimer];
}

int main(void) {
    @autoreleasepool {
        TestAudioStopBeforeEnsureCaptureSettleReopen();
        TestAudioStopWhileKeepCaptureOpenDelayedReopen();
        TestWatchdogRetriesAndFailsFast();
        TestAudioFrameCancelsWatchdog();
        TestTimerInvalidationOnStopResetAndShutdown();
        TestStartSearchToAudioStartVoicePressContract();
        TestZeroFrameStartStopLoopFailsAfterRetries();
        TestColdStartHIDButtonImmediateDiscovery();
        puts("PASS: helper settle reopen, watchdog retries, timer invalidation, 0x08->0x04 press, and cold-start HID wake");
    }
    return 0;
}
