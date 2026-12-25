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

@interface FakeCBService : NSObject
@property(nonatomic, strong) CBUUID *UUID;
@property(nonatomic, copy) NSArray *characteristics;
+ (instancetype)serviceWithUUIDString:(NSString *)uuidString;
@end

@implementation FakeCBService
+ (instancetype)serviceWithUUIDString:(NSString *)uuidString {
    FakeCBService *service = [FakeCBService new];
    service.UUID = [CBUUID UUIDWithString:uuidString];
    return service;
}
@end

@interface FakeCBCharacteristic : NSObject
@property(nonatomic, strong) CBUUID *UUID;
@property(nonatomic, copy) NSData *value;
@property(nonatomic, assign) CBCharacteristicProperties properties;
+ (instancetype)characteristicWithUUIDString:(NSString *)uuidString value:(NSData *)value;
@end

@implementation FakeCBCharacteristic
+ (instancetype)characteristicWithUUIDString:(NSString *)uuidString value:(NSData *)value {
    FakeCBCharacteristic *characteristic = [FakeCBCharacteristic new];
    characteristic.UUID = [CBUUID UUIDWithString:uuidString];
    characteristic.value = value;
    characteristic.properties = CBCharacteristicPropertyRead;
    return characteristic;
}
@end

@interface FakeCBPeripheral : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, strong) NSUUID *identifier;
@property(nonatomic, assign) CBPeripheralState state;
@property(nonatomic, weak) id<CBPeripheralDelegate> delegate;
@property(nonatomic, copy) NSArray *services;
@property(nonatomic, copy) NSArray<CBUUID *> *lastDiscoveredServiceUUIDs;
@property(nonatomic, strong) NSMutableArray *readCharacteristicRequests;
@property(nonatomic, strong) NSMutableArray<NSData *> *writtenValues;
@property(nonatomic, assign) NSUInteger discoverServicesCount;
@property(nonatomic, assign) NSUInteger discoverCharacteristicsCount;
+ (instancetype)peripheralWithName:(NSString *)name state:(CBPeripheralState)state;
- (void)discoverServices:(NSArray<CBUUID *> *)serviceUUIDs;
- (void)discoverCharacteristics:(NSArray<CBUUID *> *)characteristicUUIDs forService:(CBService *)service;
- (void)readValueForCharacteristic:(CBCharacteristic *)characteristic;
@end

@implementation FakeCBPeripheral
+ (instancetype)peripheralWithName:(NSString *)name state:(CBPeripheralState)state {
    FakeCBPeripheral *peripheral = [FakeCBPeripheral new];
    peripheral.name = name;
    peripheral.identifier = [NSUUID UUID];
    peripheral.state = state;
    peripheral.readCharacteristicRequests = [NSMutableArray array];
    peripheral.writtenValues = [NSMutableArray array];
    return peripheral;
}

- (void)discoverServices:(NSArray<CBUUID *> *)serviceUUIDs {
    self.lastDiscoveredServiceUUIDs = serviceUUIDs;
    self.discoverServicesCount++;
}

- (void)discoverCharacteristics:(NSArray<CBUUID *> *)characteristicUUIDs forService:(CBService *)service {
    self.discoverCharacteristicsCount++;
}

- (void)readValueForCharacteristic:(CBCharacteristic *)characteristic {
    [self.readCharacteristicRequests addObject:characteristic];
}

- (void)writeValue:(NSData *)data forCharacteristic:(CBCharacteristic *)characteristic type:(CBCharacteristicWriteType)type {
    (void)characteristic;
    (void)type;
    if (data) [self.writtenValues addObject:[data copy]];
}
@end

@interface FakeCBCentralManager : NSObject
@property(nonatomic, assign) CBManagerState state;
@property(nonatomic, assign) BOOL isScanning;
@property(nonatomic, assign) NSUInteger scanStartCount;
@property(nonatomic, assign) NSUInteger stopScanCount;
@property(nonatomic, strong) NSMutableArray<NSArray<CBUUID *> *> *connectedServiceQueries;
@property(nonatomic, copy) NSArray *atvvConnectedPeripherals;
@property(nonatomic, copy) NSArray *broaderConnectedPeripherals;
@property(nonatomic, strong) NSMutableDictionary<NSUUID *, FakeCBPeripheral *> *knownPeripheralsByUUID;
@property(nonatomic, strong) NSMutableArray *connectRequests;
@property(nonatomic, strong) NSMutableArray *cancelRequests;
- (NSArray<CBPeripheral *> *)retrieveConnectedPeripheralsWithServices:(NSArray<CBUUID *> *)serviceUUIDs;
- (NSArray<CBPeripheral *> *)retrievePeripheralsWithIdentifiers:(NSArray<NSUUID *> *)identifiers;
- (void)scanForPeripheralsWithServices:(NSArray<CBUUID *> *)serviceUUIDs options:(NSDictionary<NSString *, id> *)options;
- (void)stopScan;
- (void)connectPeripheral:(CBPeripheral *)peripheral options:(NSDictionary<NSString *, id> *)options;
- (void)cancelPeripheralConnection:(CBPeripheral *)peripheral;
@end

@implementation FakeCBCentralManager
- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _state = CBManagerStatePoweredOn;
    _connectedServiceQueries = [NSMutableArray array];
    _knownPeripheralsByUUID = [NSMutableDictionary dictionary];
    _connectRequests = [NSMutableArray array];
    _cancelRequests = [NSMutableArray array];
    return self;
}

- (NSArray<CBPeripheral *> *)retrieveConnectedPeripheralsWithServices:(NSArray<CBUUID *> *)serviceUUIDs {
    [self.connectedServiceQueries addObject:(serviceUUIDs ?: @[])];
    CBUUID *atvvUUID = [CBUUID UUIDWithString:ATVVServiceUUID];
    if (serviceUUIDs.count == 1 && [serviceUUIDs.firstObject isEqual:atvvUUID]) {
        return self.atvvConnectedPeripherals ?: @[];
    }
    return self.broaderConnectedPeripherals ?: @[];
}

- (NSArray<CBPeripheral *> *)retrievePeripheralsWithIdentifiers:(NSArray<NSUUID *> *)identifiers {
    NSMutableArray *results = [NSMutableArray array];
    for (NSUUID *uuid in identifiers) {
        FakeCBPeripheral *found = self.knownPeripheralsByUUID[uuid];
        if (found) [results addObject:found];
    }
    return results;
}

- (void)scanForPeripheralsWithServices:(NSArray<CBUUID *> *)serviceUUIDs options:(NSDictionary<NSString *, id> *)options {
    self.isScanning = YES;
    self.scanStartCount++;
}

- (void)stopScan {
    self.isScanning = NO;
    self.stopScanCount++;
}

- (void)connectPeripheral:(CBPeripheral *)peripheral options:(NSDictionary<NSString *, id> *)options {
    [self.connectRequests addObject:peripheral];
}

- (void)cancelPeripheralConnection:(CBPeripheral *)peripheral {
    [self.cancelRequests addObject:peripheral];
}
@end

static RemoteHelper *MakeBLETestHelper(FakeCBCentralManager **outCentral,
                                       NSMutableArray<NSDictionary *> **outEvents,
                                       NSString **outSuiteName) {
    NSMutableArray<NSDictionary *> *events = nil;
    RemoteHelper *helper = MakeTestHelper(&events, nil);
    FakeCBCentralManager *central = [FakeCBCentralManager new];
    NSString *suiteName = [NSString stringWithFormat:@"local.kkvoice.remote-helper-tests.%@", [NSUUID UUID].UUIDString];
    helper.testUserDefaults = [[NSUserDefaults alloc] initWithSuiteName:suiteName];
    helper.testBluetoothPoweredOn = YES;
    helper.central = (CBCentralManager *)central;
    if (outCentral) *outCentral = central;
    if (outEvents) *outEvents = events;
    if (outSuiteName) *outSuiteName = suiteName;
    return helper;
}

static void CleanupBLETestHelper(RemoteHelper *helper, NSString *suiteName) {
    [helper shutdown];
    if (suiteName.length > 0) {
        [helper.testUserDefaults removePersistentDomainForName:suiteName];
    }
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
        assert([LastEventOfType(events, @"audio_start")[@"delayedHostOpen"] boolValue] == NO);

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

// (i) Third-party named peripherals advertising ATVVServiceUUID (primary or overflow)
// and known remote names are accepted & connected when hidDevicePresent == YES.
static void TestThirdPartyATVVAdvertisementAcceptedWhenHIDPresent(void) {
    // 1. Third-party name "G9N9N Voice" advertising ATVVServiceUUID -> accepted & connected
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;
        central.isScanning = YES;

        FakeCBPeripheral *remote = [FakeCBPeripheral peripheralWithName:@"G9N9N Voice"
                                                                  state:CBPeripheralStateDisconnected];
        NSDictionary *adv = @{
            CBAdvertisementDataLocalNameKey: @"G9N9N Voice",
            CBAdvertisementDataServiceUUIDsKey: @[[CBUUID UUIDWithString:ATVVServiceUUID]]
        };
        [helper centralManager:(CBCentralManager *)central
         didDiscoverPeripheral:(CBPeripheral *)remote
             advertisementData:adv
                          RSSI:@(-52)];

        assert(helper.peripheral == (CBPeripheral *)remote);
        assert(central.connectRequests.count == 1);
        assert(central.connectRequests.firstObject == remote);
        assert(central.stopScanCount == 1);
        assert(CountEventsOfType(events, @"connecting") == 1);
        assert([LastEventOfType(events, @"connecting")[@"name"] isEqualToString:@"G9N9N Voice"]);

        remote.state = CBPeripheralStateConnected;
        [helper centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)remote];
        assert(CountEventsOfType(events, @"ble_connected") == 1);
        assert([LastEventOfType(events, @"ble_connected")[@"name"] isEqualToString:@"G9N9N Voice"]);
        assert(remote.discoverServicesCount == 1);
        assert([helper isRememberedATVVPeripheral:(CBPeripheral *)remote]);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 2. Third-party name "TV Remote" advertising lowercase ATVVServiceUUID -> accepted & connected
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;

        FakeCBPeripheral *remote = [FakeCBPeripheral peripheralWithName:@"TV Remote"
                                                                  state:CBPeripheralStateDisconnected];
        NSDictionary *adv = @{
            CBAdvertisementDataServiceUUIDsKey: @[[CBUUID UUIDWithString:@"ab5e0001-5a21-4f05-bc7d-af01f617b664"]]
        };
        [helper centralManager:(CBCentralManager *)central
         didDiscoverPeripheral:(CBPeripheral *)remote
             advertisementData:adv
                          RSSI:@(-48)];

        assert(helper.peripheral == (CBPeripheral *)remote);
        assert(central.connectRequests.count == 1);
        assert([LastEventOfType(events, @"connecting")[@"name"] isEqualToString:@"TV Remote"]);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 3. Blank-named peripheral advertising ATVV in CBAdvertisementDataOverflowServiceUUIDsKey -> accepted
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;

        FakeCBPeripheral *remote = [FakeCBPeripheral peripheralWithName:@""
                                                                  state:CBPeripheralStateDisconnected];
        NSDictionary *adv = @{
            CBAdvertisementDataOverflowServiceUUIDsKey: @[[CBUUID UUIDWithString:ATVVServiceUUID]]
        };
        [helper centralManager:(CBCentralManager *)central
         didDiscoverPeripheral:(CBPeripheral *)remote
             advertisementData:adv
                          RSSI:@(-60)];

        assert(helper.peripheral == (CBPeripheral *)remote);
        assert(central.connectRequests.count == 1);
        assert([LastEventOfType(events, @"connecting")[@"name"] isEqualToString:@"Chromecast Voice Remote"]);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 4. Known remote names (Chromecast Remote / Google TV Remote / Voice Remote / ATV Remote) still match by name
    NSArray<NSString *> *knownNames = @[
        @"Chromecast Remote",
        @"Google TV Remote",
        @"Voice Remote",
        @"ATV Remote"
    ];
    for (NSString *knownName in knownNames) {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;

        FakeCBPeripheral *remote = [FakeCBPeripheral peripheralWithName:@""
                                                                  state:CBPeripheralStateDisconnected];
        NSDictionary *adv = @{CBAdvertisementDataLocalNameKey: knownName};
        [helper centralManager:(CBCentralManager *)central
         didDiscoverPeripheral:(CBPeripheral *)remote
             advertisementData:adv
                          RSSI:@(-50)];

        assert(helper.peripheral == (CBPeripheral *)remote);
        assert(central.connectRequests.count == 1);

        CleanupBLETestHelper(helper, suiteName);
    }
}

// (j) startDiscoveryWindowWithDuration: queries retrieveConnectedPeripheralsWithServices:@[ATVV]
// FIRST and accepts a connected peripheral with non-standard name when hidDevicePresent == YES,
// while preserving the broader queryServices fallback.
static void TestConnectedPeripheralATVVQueryAcceptedWithNonStandardName(void) {
    // 1. Direct ATVV connected peripheral query matches non-standard name first
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;

        FakeCBPeripheral *thirdPartyRemote = [FakeCBPeripheral peripheralWithName:@"G9N9N Voice"
                                                                            state:CBPeripheralStateConnected];
        central.atvvConnectedPeripherals = @[thirdPartyRemote];

        [helper startDiscoveryWindowWithDuration:15.0];

        assert(central.connectedServiceQueries.count == 1);
        assert(central.connectedServiceQueries.firstObject.count == 1);
        assert([central.connectedServiceQueries.firstObject.firstObject isEqual:[CBUUID UUIDWithString:ATVVServiceUUID]]);
        assert(helper.peripheral == (CBPeripheral *)thirdPartyRemote);
        assert(thirdPartyRemote.discoverServicesCount == 1);
        assert(CountEventsOfType(events, @"ble_connected") == 1);
        assert([LastEventOfType(events, @"ble_connected")[@"name"] isEqualToString:@"G9N9N Voice"]);
        assert([helper isRememberedATVVPeripheral:(CBPeripheral *)thirdPartyRemote]);
        assert(central.scanStartCount == 0);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 2. Fallback to broader queryServices name check when ATVV query returns empty
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;

        FakeCBPeripheral *keyboard = [FakeCBPeripheral peripheralWithName:@"Magic Keyboard"
                                                                    state:CBPeripheralStateConnected];
        FakeCBPeripheral *googleRemote = [FakeCBPeripheral peripheralWithName:@"Google TV Remote"
                                                                        state:CBPeripheralStateConnected];
        central.atvvConnectedPeripherals = @[];
        central.broaderConnectedPeripherals = @[keyboard, googleRemote];

        [helper startDiscoveryWindowWithDuration:15.0];

        assert(central.connectedServiceQueries.count == 2);
        assert(central.connectedServiceQueries[0].count == 1);
        assert([central.connectedServiceQueries[0].firstObject isEqual:[CBUUID UUIDWithString:ATVVServiceUUID]]);
        assert(central.connectedServiceQueries[1].count == 5);
        assert(helper.peripheral == (CBPeripheral *)googleRemote);
        assert(CountEventsOfType(events, @"ble_connected") == 1);
        assert([LastEventOfType(events, @"ble_connected")[@"name"] isEqualToString:@"Google TV Remote"]);

        CleanupBLETestHelper(helper, suiteName);
    }
}

// (k) retrieveKnownChromecastPeripheral accepts a non-standard-named peripheral explicitly
// remembered via ATVV match, rejects unverified non-standard peripherals, and didDiscoverServices:
// promotes ATVV peripherals / forgets non-ATVV peripherals.
static void TestRememberedATVVPeripheralAndServiceVerification(void) {
    // 1. Third-party "G9N9N Voice" remembered via ATVV is accepted on reconnect fallback
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;

        FakeCBPeripheral *thirdPartyRemote = [FakeCBPeripheral peripheralWithName:@"G9N9N Voice"
                                                                            state:CBPeripheralStateDisconnected];
        central.knownPeripheralsByUUID[thirdPartyRemote.identifier] = thirdPartyRemote;
        [helper rememberChromecastPeripheral:(CBPeripheral *)thirdPartyRemote atvvVerified:YES];

        [helper startDiscoveryWindowWithDuration:15.0];

        assert(helper.peripheral == (CBPeripheral *)thirdPartyRemote);
        assert(central.connectRequests.count == 1);
        assert(central.connectRequests.firstObject == thirdPartyRemote);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 2. Unverified peripheral with non-standard name in raw UUID key is rejected
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;

        FakeCBPeripheral *keyboard = [FakeCBPeripheral peripheralWithName:@"Magic Keyboard"
                                                                    state:CBPeripheralStateDisconnected];
        central.knownPeripheralsByUUID[keyboard.identifier] = keyboard;
        [helper.testUserDefaults setObject:keyboard.identifier.UUIDString forKey:kLastChromecastPeripheralUUIDKey];

        assert([helper retrieveKnownChromecastPeripheral] == nil);
        [helper startDiscoveryWindowWithDuration:15.0];
        assert(helper.peripheral == nil);
        assert(central.connectRequests.count == 0);
        assert(central.scanStartCount == 1);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 3. didDiscoverServices: upgrades ATVV peripheral to verified, and forgets non-ATVV peripheral
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = YES;

        FakeCBPeripheral *voiceRemote = [FakeCBPeripheral peripheralWithName:@"Voice Remote"
                                                                       state:CBPeripheralStateConnected];
        [helper connectPeripheral:(CBPeripheral *)voiceRemote matchedViaATVV:NO];
        assert(![helper isRememberedATVVPeripheral:(CBPeripheral *)voiceRemote]);

        voiceRemote.services = @[[FakeCBService serviceWithUUIDString:ATVVServiceUUID]];
        [helper peripheral:(CBPeripheral *)voiceRemote didDiscoverServices:nil];
        assert([helper isRememberedATVVPeripheral:(CBPeripheral *)voiceRemote]);
        assert(voiceRemote.discoverCharacteristicsCount == 1);

        // Non-ATVV peripheral whose service discovery completes without ATVV is forgotten & disconnected
        FakeCBPeripheral *bogus = [FakeCBPeripheral peripheralWithName:@"Voice Remote"
                                                                 state:CBPeripheralStateConnected];
        [helper connectPeripheral:(CBPeripheral *)bogus matchedViaATVV:NO];
        bogus.services = @[[FakeCBService serviceWithUUIDString:BatteryServiceUUID]];
        [helper peripheral:(CBPeripheral *)bogus didDiscoverServices:nil];
        assert([helper.testUserDefaults stringForKey:kLastChromecastPeripheralUUIDKey] == nil);
        assert(central.cancelRequests.lastObject == bogus);

        CleanupBLETestHelper(helper, suiteName);
    }
}

// (l) Unrelated peripherals WITHOUT ATVVServiceUUID and WITHOUT matching known name,
// plus explicitly excluded vendor remotes (even if advertising ATVV), are rejected.
static void TestUnrelatedPeripheralRejectedWhenHIDPresent(void) {
    FakeCBCentralManager *central = nil;
    NSMutableArray<NSDictionary *> *events = nil;
    NSString *suiteName = nil;
    RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
    helper.hidDevicePresent = YES;

    FakeCBPeripheral *keyboard = [FakeCBPeripheral peripheralWithName:@"Keychron K2"
                                                                state:CBPeripheralStateDisconnected];
    FakeCBPeripheral *mouse = [FakeCBPeripheral peripheralWithName:@"Logitech G102"
                                                             state:CBPeripheralStateDisconnected];
    FakeCBPeripheral *tvRemote = [FakeCBPeripheral peripheralWithName:@"TV Remote"
                                                                state:CBPeripheralStateDisconnected];
    FakeCBPeripheral *unnamed = [FakeCBPeripheral peripheralWithName:@""
                                                               state:CBPeripheralStateDisconnected];
    FakeCBPeripheral *xiaomi = [FakeCBPeripheral peripheralWithName:@"Xiaomi Mi Remote"
                                                              state:CBPeripheralStateDisconnected];
    FakeCBPeripheral *siri = [FakeCBPeripheral peripheralWithName:@"Siri Remote"
                                                            state:CBPeripheralStateDisconnected];
    FakeCBPeripheral *fireTV = [FakeCBPeripheral peripheralWithName:@"Fire TV Voice Remote"
                                                              state:CBPeripheralStateDisconnected];
    FakeCBPeripheral *roku = [FakeCBPeripheral peripheralWithName:@"Roku Voice Remote"
                                                            state:CBPeripheralStateDisconnected];
    FakeCBPeripheral *shield = [FakeCBPeripheral peripheralWithName:@"NVIDIA Shield"
                                                              state:CBPeripheralStateDisconnected];

    NSDictionary *hidOnlyAdv = @{
        CBAdvertisementDataServiceUUIDsKey: @[[CBUUID UUIDWithString:@"1812"]]
    };
    NSDictionary *atvvAdv = @{
        CBAdvertisementDataServiceUUIDsKey: @[[CBUUID UUIDWithString:ATVVServiceUUID]]
    };

    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)keyboard advertisementData:hidOnlyAdv RSSI:@(-45)];
    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)mouse advertisementData:hidOnlyAdv RSSI:@(-45)];
    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)tvRemote advertisementData:@{} RSSI:@(-45)];
    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)unnamed advertisementData:@{} RSSI:@(-45)];
    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)xiaomi advertisementData:atvvAdv RSSI:@(-45)];
    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)siri advertisementData:atvvAdv RSSI:@(-45)];
    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)fireTV advertisementData:atvvAdv RSSI:@(-45)];
    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)roku advertisementData:atvvAdv RSSI:@(-45)];
    [helper centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)shield advertisementData:atvvAdv RSSI:@(-45)];

    assert(helper.peripheral == nil);
    assert(central.connectRequests.count == 0);
    assert(central.stopScanCount == 0);

    // Also verify pollOrScanForRemote ignores unrelated/excluded connected peripherals
    central.atvvConnectedPeripherals = @[xiaomi, fireTV, shield];
    central.broaderConnectedPeripherals = @[keyboard, mouse, tvRemote, unnamed, siri, roku];
    [helper startDiscoveryWindowWithDuration:15.0];

    assert(helper.peripheral == nil);
    assert(central.connectRequests.count == 0);
    assert(central.scanStartCount == 1);

    CleanupBLETestHelper(helper, suiteName);
}

// (m) Unlocked BLE ATVV discovery: non-0x18D1:0x9450 Google/Android TV remotes (GY3LE,
// Remote G10, G20S PRO BLE, UR02, Chromecast, ATVV-advertising remotes) can connect even
// when hidDevicePresent == NO, while unrelated & excluded BLE devices stay strictly rejected.
static void TestBLEUnlockedForGoogleLookalikesWhenHIDAbsent(void) {
    NSArray<NSString *> *lookalikeNames = @[
        @"GY3LE",
        @"Google TV Streamer Remote",
        @"Remote G10",
        @"G20S PRO BLE",
        @"UR02",
        @"Chromecast",
        @"Android TV Remote"
    ];
    for (NSString *remoteName in lookalikeNames) {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = NO;

        FakeCBPeripheral *remote = [FakeCBPeripheral peripheralWithName:remoteName
                                                                  state:CBPeripheralStateConnected];
        central.broaderConnectedPeripherals = @[remote];

        [helper startDiscoveryWindowWithDuration:15.0];
        assert(helper.peripheral == (CBPeripheral *)remote);
        assert(CountEventsOfType(events, @"ble_connected") == 1);
        NSDictionary *bleConnected = LastEventOfType(events, @"ble_connected");
        assert([bleConnected[@"name"] isEqualToString:remoteName]);
        assert([bleConnected[@"peripheralUuid"] isEqualToString:remote.identifier.UUIDString]);
        assert(remote.discoverServicesCount == 1);

        CleanupBLETestHelper(helper, suiteName);
    }

    // Unrelated & excluded peripherals remain rejected even when hidDevicePresent == NO
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.hidDevicePresent = NO;

        FakeCBPeripheral *keyboard = [FakeCBPeripheral peripheralWithName:@"Magic Keyboard"
                                                                    state:CBPeripheralStateConnected];
        FakeCBPeripheral *appleTV = [FakeCBPeripheral peripheralWithName:@"Apple TV Remote"
                                                                   state:CBPeripheralStateConnected];
        FakeCBPeripheral *miRC = [FakeCBPeripheral peripheralWithName:@"Mi RC"
                                                                state:CBPeripheralStateConnected];
        central.atvvConnectedPeripherals = @[appleTV, miRC];
        central.broaderConnectedPeripherals = @[keyboard, appleTV, miRC];

        [helper startDiscoveryWindowWithDuration:15.0];
        assert(helper.peripheral == nil);
        assert(central.connectRequests.count == 0);
        assert(central.scanStartCount == 1);

        CleanupBLETestHelper(helper, suiteName);
    }
}

// (n) Cancelling App Switcher posts a deferred Escape KeyUp (flags=0) after Command Up
// so session-level CGEventTaps cannot be left with Escape stuck when WindowServer drops
// the immediate Cmd+Escape KeyUp during Dock special-key exit.
static void TestAppSwitcherCancelPostsTrailingEscapeKeyUp(void) {
    // 1. Cancel (commit=NO) with Escape not physically held -> trailing Escape KeyUp posted
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
        helper.appSwitcherEscapeReleaseDelaySeconds = 0.015;
        helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
            [postedKeys addObject:@{
                @"keyCode": @(keyCode),
                @"down": @(down),
                @"flags": @(flags)
            }];
        };

        helper.appSwitcherActive = YES;
        helper.appSwitcherCommandDown = YES;
        [helper finishAppSwitcher:NO];

        // Immediate sequence: Escape Down (Cmd), Escape Up (Cmd), Command Up (0)
        assert(postedKeys.count == 3);
        assert([postedKeys[0][@"keyCode"] unsignedShortValue] == 0x35 && [postedKeys[0][@"down"] boolValue] == YES);
        assert([postedKeys[1][@"keyCode"] unsignedShortValue] == 0x35 && [postedKeys[1][@"down"] boolValue] == NO);
        assert([postedKeys[2][@"keyCode"] unsignedShortValue] == 0x37 && [postedKeys[2][@"down"] boolValue] == NO);

        SpinRunLoop(0.030);
        assert(postedKeys.count == 4);
        assert([postedKeys[3][@"keyCode"] unsignedShortValue] == 0x35);
        assert([postedKeys[3][@"down"] boolValue] == NO);
        assert([postedKeys[3][@"flags"] unsignedLongLongValue] == 0);
        [helper shutdown];
    }

    // 2. Commit (commit=YES) -> no Escape events at all
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
        helper.appSwitcherEscapeReleaseDelaySeconds = 0.015;
        helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
            [postedKeys addObject:@{@"keyCode": @(keyCode), @"down": @(down), @"flags": @(flags)}];
        };

        helper.appSwitcherActive = YES;
        helper.appSwitcherCommandDown = YES;
        [helper finishAppSwitcher:YES];

        SpinRunLoop(0.030);
        assert(postedKeys.count == 1);
        assert([postedKeys[0][@"keyCode"] unsignedShortValue] == 0x37 && [postedKeys[0][@"down"] boolValue] == NO);
        [helper shutdown];
    }

    // 3. Physical Escape still held -> trailing Escape KeyUp suppressed
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
        helper.appSwitcherEscapeReleaseDelaySeconds = 0.015;
        helper.testEscapePhysicallyHeld = YES;
        helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
            [postedKeys addObject:@{@"keyCode": @(keyCode), @"down": @(down), @"flags": @(flags)}];
        };

        helper.appSwitcherActive = YES;
        helper.appSwitcherCommandDown = YES;
        [helper finishAppSwitcher:NO];

        SpinRunLoop(0.030);
        assert(postedKeys.count == 3);
        [helper shutdown];
    }

    // 4. App Switcher reopened before delay elapses -> stale trailing Escape KeyUp suppressed
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
        helper.appSwitcherEscapeReleaseDelaySeconds = 0.025;
        helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
            [postedKeys addObject:@{@"keyCode": @(keyCode), @"down": @(down), @"flags": @(flags)}];
        };

        helper.appSwitcherActive = YES;
        helper.appSwitcherCommandDown = YES;
        [helper finishAppSwitcher:NO];
        assert(postedKeys.count == 3);

        // Simulate reopening App Switcher before the 25ms cleanup fires
        helper.appSwitcherActive = YES;
        helper.appSwitcherGeneration++;
        SpinRunLoop(0.040);
        assert(postedKeys.count == 3);

        helper.appSwitcherActive = NO;
        [helper shutdown];
    }

    // 5. System Escape state polluted by swallowed synthetic KeyUp (testEscapeStuckInSystem = YES)
    // must NOT self-sabotage: trailing Escape KeyUp still fires and retries until cleared.
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
        helper.appSwitcherEscapeReleaseDelaySeconds = 0.012;
        helper.testEscapeStuckInSystem = YES;
        __block NSUInteger trailingReleases = 0;
        __weak RemoteHelper *weakHelper = helper;
        helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
            [postedKeys addObject:@{@"keyCode": @(keyCode), @"down": @(down), @"flags": @(flags)}];
            if (keyCode == 0x35 && !down && flags == 0) {
                trailingReleases++;
                // Simulate Dock still swallowing attempt 0, then clearing on attempt 1.
                if (trailingReleases >= 2) {
                    weakHelper.testEscapeStuckInSystem = NO;
                }
            }
        };

        helper.appSwitcherActive = YES;
        helper.appSwitcherCommandDown = YES;
        [helper finishAppSwitcher:NO];
        assert(postedKeys.count == 3);

        SpinRunLoop(0.060);
        assert(trailingReleases == 2);
        assert(!helper.testEscapeStuckInSystem);
        assert(postedKeys.count == 5);
        [helper shutdown];
    }

    // 6. Physical Escape pressed to cancel App Switcher (appSwitcherEscapeDown = YES)
    // consumes physical KeyDown/KeyUp when keyboard tap stays active AND still posts trailing synthetic Escape KeyUp.
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
        helper.keyboardConfig = @{@"enabled": @YES, @"key": @"LeftControl", @"modifiers": @[], @"captureCancelOnly": @NO};
        helper.appSwitcherEscapeReleaseDelaySeconds = 0.015;
        helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
            [postedKeys addObject:@{@"keyCode": @(keyCode), @"down": @(down), @"flags": @(flags)}];
        };

        helper.appSwitcherActive = YES;
        helper.appSwitcherCommandDown = YES;
        CGEventRef physEscDown = CGEventCreateKeyboardEvent(NULL, 0x35, true);
        CGEventRef physEscUp = CGEventCreateKeyboardEvent(NULL, 0x35, false);
        assert([helper handleKeyboardType:kCGEventKeyDown event:physEscDown] == YES);
        assert(helper.physicalEscapeDown == YES);
        assert(helper.appSwitcherEscapeDown == YES);
        assert(helper.isEscapeKeyPhysicallyHeld == NO);

        // User still holding physical Esc past 15ms -> trailing synthetic KeyUp still fires!
        SpinRunLoop(0.030);
        assert(postedKeys.count == 4);
        assert([postedKeys[3][@"keyCode"] unsignedShortValue] == 0x35 && [postedKeys[3][@"down"] boolValue] == NO);

        assert([helper handleKeyboardType:kCGEventKeyUp event:physEscUp] == YES);
        assert(helper.physicalEscapeDown == NO);
        assert(helper.appSwitcherEscapeDown == NO);
        CFRelease(physEscDown);
        CFRelease(physEscUp);
        [helper shutdown];
    }

    // 7. Defense-in-depth: ensure_capture heals stuck system Escape state before recording starts,
    // while doing nothing when system Escape state is clean or physical Escape is held.
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
        __weak RemoteHelper *weakHelper = helper;
        helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
            [postedKeys addObject:@{@"keyCode": @(keyCode), @"down": @(down), @"flags": @(flags)}];
            if (keyCode == 0x35 && !down && flags == 0) {
                weakHelper.testEscapeStuckInSystem = NO;
            }
        };

        // Clean system state -> 0 key events on ensure_capture
        [helper handleCommand:@{@"type": @"ensure_capture"}];
        assert(postedKeys.count == 0);
        [helper handleCommand:@{@"type": @"stop_capture"}];

        // Stuck system Escape state -> ensure_capture immediately posts Escape KeyUp (flags=0)
        helper.testEscapeStuckInSystem = YES;
        [helper handleCommand:@{@"type": @"ensure_capture"}];
        assert(postedKeys.count == 1);
        assert([postedKeys[0][@"keyCode"] unsignedShortValue] == 0x35);
        assert([postedKeys[0][@"down"] boolValue] == NO);
        assert([postedKeys[0][@"flags"] unsignedLongLongValue] == 0);
        assert(!helper.testEscapeStuckInSystem);
        [helper handleCommand:@{@"type": @"stop_capture"}];
        [helper shutdown];
    }
}

// (o) Keyboard/Mouse HID collections (e.g. zhuhai_jieli ATVV clones) are classified as
// privileged input so macOS never rejects them with kIOReturnNotPrivileged (0xe00002c1),
// while pure Consumer Control remotes (official Google G9N9N) continue to be seized.
static void TestHIDPrivilegedInputClassification(void) {
    // 1. Official Google G9N9N (Consumer Control only) -> NOT privileged (seizable)
    NSArray *officialPairs = @[
        @{@(kIOHIDDeviceUsagePageKey): @(kHIDPage_Consumer), @(kIOHIDDeviceUsageKey): @(kHIDUsage_Csmr_ConsumerControl)}
    ];
    assert(HIDUsagePairsDeclarePrivilegedInput(@(kHIDPage_Consumer), @(kHIDUsage_Csmr_ConsumerControl), officialPairs) == NO);

    // 2. zhuhai_jieli clone (Primary Keyboard + Consumer + Mouse) -> privileged (shared mode)
    NSArray *jieliPairs = @[
        @{@(kIOHIDDeviceUsagePageKey): @(kHIDPage_GenericDesktop), @(kIOHIDDeviceUsageKey): @(kHIDUsage_GD_Keyboard)},
        @{@(kIOHIDDeviceUsagePageKey): @(kHIDPage_Consumer), @(kIOHIDDeviceUsageKey): @(kHIDUsage_Csmr_ConsumerControl)},
        @{@(kIOHIDDeviceUsagePageKey): @(kHIDPage_GenericDesktop), @(kIOHIDDeviceUsageKey): @(kHIDUsage_GD_Mouse)}
    ];
    assert(HIDUsagePairsDeclarePrivilegedInput(@(kHIDPage_GenericDesktop), @(kHIDUsage_GD_Keyboard), jieliPairs) == YES);

    // 3. Consumer-primary clone with secondary Keyboard or Mouse pair -> privileged (shared mode)
    NSArray *hybridKeyboardPairs = @[
        @{@(kIOHIDDeviceUsagePageKey): @(kHIDPage_Consumer), @(kIOHIDDeviceUsageKey): @(kHIDUsage_Csmr_ConsumerControl)},
        @{@(kIOHIDDeviceUsagePageKey): @(kHIDPage_GenericDesktop), @(kIOHIDDeviceUsageKey): @(kHIDUsage_GD_Keyboard)}
    ];
    assert(HIDUsagePairsDeclarePrivilegedInput(@(kHIDPage_Consumer), @(kHIDUsage_Csmr_ConsumerControl), hybridKeyboardPairs) == YES);

    NSArray *hybridMousePairs = @[
        @{@(kIOHIDDeviceUsagePageKey): @(kHIDPage_Consumer), @(kIOHIDDeviceUsageKey): @(kHIDUsage_Csmr_ConsumerControl)},
        @{@(kIOHIDDeviceUsagePageKey): @(kHIDPage_GenericDesktop), @(kIOHIDDeviceUsageKey): @(kHIDUsage_GD_Mouse)}
    ];
    assert(HIDUsagePairsDeclarePrivilegedInput(@(kHIDPage_Consumer), @(kHIDUsage_Csmr_ConsumerControl), hybridMousePairs) == YES);

    // 4. Nil/missing metadata -> NOT classified as privileged (attempt seize with runtime fallback)
    assert(HIDUsagePairsDeclarePrivilegedInput(nil, nil, nil) == NO);
}

// (p) Variant B / JieLi ATVV 1.0 adaptive flow:
// (i) Direct 04 03 streaming emits voice_press (voiceButtonPressed=YES), delivers zero-delay
//     audio without a colliding 0C 00, defers reopen on physical-release 00 02 so hold-to-talk
//     stop_capture can cancel cleanly (while still reopening after reopenDelaySeconds if capture
//     stays open), and reopens immediately (0ms) on non-button-pressed mid-stream 00 02;
// (ii) Zero-frame fallback on 04 03 sends 0C 00 after reopenDelaySeconds, emits shortTap
//     voice_release on stale 00 02 after 04 00 02 00 without dropping stream, streams 128B ADPCM,
//     and closes cleanly on 2nd 04 03 with 0D 00;
// (iii) 2nd 04 03 during direct 04 03 HTT stream closes active streamID cleanly.
static void TestDelayedHostOpenATVVCloneFlow(void) {
    // (i) Zero-delay immediate audio on 04 03 + deferred reopen on physical-release 00 02
    //     + immediate 0ms reopen on non-button-pressed mid-stream 00 02
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.reopenDelaySeconds = 0.020;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.150;
        helper.remoteVariant = KKGoogleRemoteVariantConsumerCloneB;

        const uint8_t cloneCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xA0, 0x01, 0x00};
        [helper handleControl:BytesData(cloneCaps, sizeof(cloneCaps))];
        assert(helper.remoteUsesDelayedHostOpenATVV == YES);
        assert(helper.frameSize == 160);

        const uint8_t voicePress1[] = {0x04, 0x03, 0x02, 0x0C};
        [helper handleControl:BytesData(voicePress1, sizeof(voicePress1))];
        assert(CountEventsOfType(events, @"voice_press") == 1);
        assert(CountEventsOfType(events, @"voice_release") == 0);
        assert(helper.voiceButtonPressed == YES);
        assert(helper.isStreaming == YES);
        assert(helper.delayedHostOpenPendingCheck == YES);
        assert(helper.streamID == 0x0C);

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        assert(helper.reopenTimer != nil);

        // Immediate ADPCM frame arrives on 04 03 before reopenDelaySeconds -> zero-delay audio_frame!
        uint8_t adpcm[128];
        memset(adpcm, 0x2B, sizeof(adpcm));
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 1);
        assert(helper.delayedHostOpenPendingCheck == NO);
        assert(helper.reopenTimer == nil);

        // Past reopenDelaySeconds: must NEVER send a colliding 0C 00 mid-stream.
        SpinRunLoop(0.035);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);

        // Physical release sends 00 02 while keepCaptureOpen == YES -> emits normal voice_release
        // (no shortTap) and defers 0C 00 via reopenTimer so AppModel can stop_capture cleanly.
        const uint8_t physStop[] = {0x00, 0x02};
        [helper handleControl:BytesData(physStop, sizeof(physStop))];
        assert(CountEventsOfType(events, @"voice_release") == 1);
        assert(LastEventOfType(events, @"voice_release")[@"shortTap"] == nil);
        assert(helper.voiceButtonPressed == NO);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        assert(helper.reopenTimer != nil);

        // If AppModel keeps capture open past reopenDelaySeconds, deferred reopen sends 0C 00.
        SpinRunLoop(0.035);
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);
        const uint8_t expectedOpen[] = {0x0C, 0x00};
        assert([commands.lastObject isEqualToData:BytesData(expectedOpen, sizeof(expectedOpen))]);
        assert(helper.reopenTimer == nil);

        // Host stream starts and continues streaming cleanly.
        const uint8_t hostOpenAck[] = {0x04, 0x00, 0x02, 0x00};
        [helper handleControl:BytesData(hostOpenAck, sizeof(hostOpenAck))];
        assert(helper.streamID == 0x00);
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 2);

        // Non-button-pressed mid-stream 00 02 recovery still reopens immediately (0ms).
        [helper handleControl:BytesData(physStop, sizeof(physStop))];
        assert(CountCommandsStartingWith(commands, 0x0C) == 2);
        assert(helper.reopenTimer == nil);
        [helper handleControl:BytesData(hostOpenAck, sizeof(hostOpenAck))];

        // 2nd voice press preserves streamID=0x00 and stop_capture sends {0x0D, 0x00}.
        const uint8_t voicePress2[] = {0x04, 0x03, 0x02, 0x0D};
        [helper handleControl:BytesData(voicePress2, sizeof(voicePress2))];
        assert(CountEventsOfType(events, @"voice_press") == 2);
        assert(CountEventsOfType(events, @"voice_release") == 2);
        assert(helper.streamID == 0x00);

        [helper handleCommand:@{@"type": @"stop_capture"}];
        const uint8_t expectedClose[] = {0x0D, 0x00};
        assert(CountCommandsStartingWith(commands, 0x0D) == 1);
        assert([commands.lastObject isEqualToData:BytesData(expectedClose, sizeof(expectedClose))]);
        [helper shutdown];
    }

    // (ii) Zero-frame fallback on 04 03 (zhuhai_jieli frameSize=247) + stale 00 02 protection
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.reopenDelaySeconds = 0.015;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.150;

        // 1. Capabilities handshake matching zhuhai_jieli: 0B 01 00 02 03 00 F7 01 00
        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];
        assert(helper.remoteUsesDelayedHostOpenATVV == YES);
        assert(helper.frameSize == 247);

        // 2. Voice #1 press (04 03 02 0C) -> emits voice_press only (voiceButtonPressed=YES)
        // and arms adaptive check (isStreaming=YES, delayedHostOpenPendingCheck=YES).
        const uint8_t voicePress1[] = {0x04, 0x03, 0x02, 0x0C};
        [helper handleControl:BytesData(voicePress1, sizeof(voicePress1))];
        assert(CountEventsOfType(events, @"voice_press") == 1);
        assert(CountEventsOfType(events, @"voice_release") == 0);
        assert(helper.voiceButtonPressed == YES);
        assert(helper.isStreaming == YES);
        assert(helper.delayedHostOpenPendingCheck == YES);

        // 3. ensure_capture waits reopenDelaySeconds; with 0 frames arriving, falls back to {0x0C, 0x00}.
        [helper handleCommand:@{@"type": @"ensure_capture"}];
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        SpinRunLoop(0.030);
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);
        assert(helper.delayedHostOpenPendingCheck == NO);
        const uint8_t expectedOpen[] = {0x0C, 0x00};
        assert([commands.lastObject isEqualToData:BytesData(expectedOpen, sizeof(expectedOpen))]);

        // 4. Remote acks host MIC_OPEN (04 00 02 00), then emits stale button timeout (00 02)
        // ~900ms later before streaming AUDIO #1..#N.
        const uint8_t hostOpenAck[] = {0x04, 0x00, 0x02, 0x00};
        const uint8_t staleTimeout[] = {0x00, 0x02};
        [helper handleControl:BytesData(hostOpenAck, sizeof(hostOpenAck))];
        assert(helper.isStreaming);
        assert(helper.streamID == 0x00);
        assert(helper.delayedHostOpenAwaitingAudio);

        [helper handleControl:BytesData(staleTimeout, sizeof(staleTimeout))];
        // Emits shortTap voice_release so AppModel latches hands-free, while keeping
        // isStreaming=YES and without re-sending MIC_OPEN.
        assert(helper.isStreaming);
        assert(helper.voiceButtonPressed == NO);
        assert(CountEventsOfType(events, @"voice_release") == 1);
        assert([LastEventOfType(events, @"voice_release")[@"shortTap"] boolValue] == YES);
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);
        assert(CountEventsOfType(events, @"audio_stop_ignored_stale_button_timeout") == 1);

        // 5. Continuous 128-byte ADPCM audio frames arrive right after stale 00 02 -> decoded & emitted!
        uint8_t adpcm[128];
        memset(adpcm, 0x3A, sizeof(adpcm));
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 1);
        assert(!helper.delayedHostOpenAwaitingAudio);
        assert(helper.micOpenWatchdogTimer == nil);

        // 6. Voice #2 press (04 03 02 0D) while recording -> emits 2nd tap pair & preserves streamID=0x00!
        const uint8_t voicePress2[] = {0x04, 0x03, 0x02, 0x0D};
        [helper handleControl:BytesData(voicePress2, sizeof(voicePress2))];
        assert(CountEventsOfType(events, @"voice_press") == 2);
        assert(CountEventsOfType(events, @"voice_release") == 2);
        assert(helper.streamID == 0x00);

        // 7. stop_capture sends MIC_CLOSE {0x0D, 0x00} cleanly.
        [helper handleCommand:@{@"type": @"stop_capture"}];
        const uint8_t expectedClose[] = {0x0D, 0x00};
        assert(CountCommandsStartingWith(commands, 0x0D) == 1);
        assert([commands.lastObject isEqualToData:BytesData(expectedClose, sizeof(expectedClose))]);

        // 8. Trailing stale 00 02 after stop_capture is harmlessly ignored.
        [helper handleControl:BytesData(staleTimeout, sizeof(staleTimeout))];
        assert(CountEventsOfType(events, @"voice_release") == 2);
        assert(!helper.keepCaptureOpen);
        [helper shutdown];
    }

    // (iii) 2nd 04 03 while still in direct 04 03 HTT stream closes active streamID (0x0C)
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.remoteVariant = KKGoogleRemoteVariantConsumerCloneB;
        const uint8_t cloneCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xA0, 0x01, 0x00};
        [helper handleControl:BytesData(cloneCaps, sizeof(cloneCaps))];

        const uint8_t voicePress1[] = {0x04, 0x03, 0x02, 0x0C};
        [helper handleControl:BytesData(voicePress1, sizeof(voicePress1))];
        [helper handleCommand:@{@"type": @"ensure_capture"}];
        uint8_t adpcm[64];
        memset(adpcm, 0x11, sizeof(adpcm));
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 1);

        const uint8_t voicePress2[] = {0x04, 0x03, 0x02, 0x0D};
        [helper handleControl:BytesData(voicePress2, sizeof(voicePress2))];
        assert(helper.streamID == 0x0C);
        [helper handleCommand:@{@"type": @"stop_capture"}];
        const uint8_t expectedClose[] = {0x0D, 0x0C};
        assert(CountCommandsStartingWith(commands, 0x0D) == 1);
        assert([commands.lastObject isEqualToData:BytesData(expectedClose, sizeof(expectedClose))]);
        [helper shutdown];
    }
}

// (q) Variant B Report ID 0x02 (2B/3B/4B) + handleHIDUsagePage:usage:value: dedup & cold-start "09" wake.
static void TestVariantBHIDReportAndUsageValueDecoding(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    NSMutableArray<NSData *> *commands = nil;
    RemoteHelper *helper = MakeTestHelper(&events, &commands);
    helper.testBluetoothPoweredOn = YES;

    // 1. 2-byte Report ID 0x02 (Consumer Menu Up 0x0042 -> "03") + duplicate HID value callback dedup
    const uint8_t r2_up[] = {0x42, 0x00};
    const uint8_t r2_rel[] = {0x00, 0x00};
    [helper handleReportID:0x02 data:BytesData(r2_up, sizeof(r2_up))];
    assert(CountEventsOfType(events, @"button_down") == 1);
    assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"03"]);

    // Duplicate value callback for same button must NOT emit a 2nd button_down
    [helper handleHIDUsagePage:kHIDPage_Consumer usage:0x0042 value:1];
    assert(CountEventsOfType(events, @"button_down") == 1);

    // Unmapped usage / unknown report ID / mismatched release must NOT disturb held "03"
    const uint8_t r2_unmapped[] = {0x02, 0xFF, 0x00};
    const uint8_t r3_unknown[] = {0x03, 0x42, 0x00};
    [helper handleReportID:0x02 data:BytesData(r2_unmapped, sizeof(r2_unmapped))];
    [helper handleReportID:0x03 data:BytesData(r3_unknown, sizeof(r3_unknown))];
    [helper handleHIDUsagePage:kHIDPage_GenericDesktop usage:0x0030 value:5];
    [helper handleHIDUsagePage:kHIDPage_Consumer usage:0x00010042 value:0];
    [helper handleHIDUsagePage:kHIDPage_Consumer usage:0x0043 value:0];
    assert(CountEventsOfType(events, @"button_up") == 0);
    assert([helper.lastUsage isEqualToString:@"03"]);

    // Release via value callback, followed by duplicate Report ID 0x02 release -> only 1 button_up
    [helper handleHIDUsagePage:kHIDPage_Consumer usage:0x0042 value:0];
    assert(CountEventsOfType(events, @"button_up") == 1);
    assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"03"]);
    [helper handleReportID:0x02 data:BytesData(r2_rel, sizeof(r2_rel))];
    assert(CountEventsOfType(events, @"button_up") == 1);

    // 2. 3-byte Report ID 0x02 (AC Back 0x0224 -> "0B")
    const uint8_t r3_back[] = {0x02, 0x24, 0x02};
    const uint8_t r3_rel[] = {0x02, 0x00, 0x00};
    [helper handleReportID:0x02 data:BytesData(r3_back, sizeof(r3_back))];
    assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"0B"]);
    [helper handleReportID:0x02 data:BytesData(r3_rel, sizeof(r3_rel))];
    assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"0B"]);

    // 3. 4-byte Report ID 0x02 (AC Search / Voice 0x0221 -> "09") triggers 15s cold-start discovery
    NSUInteger prevDiscCount = helper.testDiscoveryWindowStartCount;
    const uint8_t r4_voice[] = {0x02, 0x21, 0x02, 0x00};
    const uint8_t r4_rel[] = {0x02, 0x00, 0x00, 0x00};
    [helper handleReportID:0x02 data:BytesData(r4_voice, sizeof(r4_voice))];
    assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"09"]);
    assert(helper.testDiscoveryWindowStartCount == prevDiscCount + 1);
    assert(fabs(helper.testLastDiscoveryWindowDuration - 15.0) < 1e-6);
    [helper handleReportID:0x02 data:BytesData(r4_rel, sizeof(r4_rel))];
    assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"09"]);
    assert(CountEventsOfType(events, @"voice_release") == 0);

    // 4. Value-only Keyboard usage (0x07, 0x0050 Left -> "05") and Consumer Voice (0x0C, 0x0221 -> "09")
    [helper handleHIDUsagePage:kHIDPage_KeyboardOrKeypad usage:0x0050 value:1];
    assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"05"]);
    [helper handleHIDUsagePage:kHIDPage_KeyboardOrKeypad usage:0x0050 value:0];
    assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"05"]);

    prevDiscCount = helper.testDiscoveryWindowStartCount;
    [helper handleHIDUsagePage:kHIDPage_Consumer usage:0x0221 value:1];
    assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"09"]);
    assert(helper.testDiscoveryWindowStartCount == prevDiscCount + 1);
    [helper handleHIDUsagePage:kHIDPage_Consumer usage:0x0221 value:0];
    assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"09"]);

    [helper shutdown];
}

// (r) Variant A 10-byte CAPS_RESP (frameSize=240 with trailing 0x1A) parses cleanly and
// never enables remoteUsesDelayedHostOpenATVV; GET_CAPS writes {0x0A,0x01,0x00,0x00,0x02,0x03}.
static void TestVariantA10ByteCapabilitiesAndGetCapsBytes(void) {
    // 1. Variant A REV 0x0110 10-byte CAPS_RESP (frameSize=240)
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.remoteVariant = KKGoogleRemoteVariantOfficialA;
        helper.capsVersion = 0;
        helper.codec = 0;
        helper.frameSize = 0;

        const uint8_t variantA10ByteCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF0, 0x01, 0x00, 0x1A};
        [helper handleControl:BytesData(variantA10ByteCaps, sizeof(variantA10ByteCaps))];
        assert(helper.capsVersion == 0x0100);
        assert(helper.codec == 0x02);
        assert(helper.frameSize == 240);
        assert(helper.remoteUsesDelayedHostOpenATVV == NO);
        assert(CountEventsOfType(events, @"device_ready") == 1);
        NSDictionary *ready = LastEventOfType(events, @"device_ready");
        assert([ready[@"protocolVersion"] isEqualToString:@"1.0"]);
        assert([ready[@"sampleRate"] integerValue] == 16000);
        assert([ready[@"frameSize"] integerValue] == 240);
        [helper shutdown];
    }

    // 2. Variant A with unknown HID variant and 10-byte frameSize=240 still stays non-delayed
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.remoteVariant = KKGoogleRemoteVariantUnknown;
        const uint8_t variantA10ByteCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF0, 0x01, 0x00, 0x1A};
        [helper handleControl:BytesData(variantA10ByteCaps, sizeof(variantA10ByteCaps))];
        assert(helper.frameSize == 240);
        assert(helper.remoteUsesDelayedHostOpenATVV == NO);
        [helper shutdown];
    }

    // 3. requestCapabilitiesIfReady sends ATVV v1.0 8k+16k HTT GET_CAPS {0x0A,0x01,0x00,0x00,0x03,0x03}
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.capsVersion = 0;
        helper.peripheral = (CBPeripheral *)[FakeCBPeripheral peripheralWithName:@"Chromecast Remote"
                                                                           state:CBPeripheralStateConnected];
        FakeCBCharacteristic *cmdChar = [FakeCBCharacteristic new];
        cmdChar.properties = CBCharacteristicPropertyWrite;
        helper.commandCharacteristic = (CBCharacteristic *)cmdChar;
        helper.audioNotificationReady = YES;
        helper.controlNotificationReady = YES;

        [helper requestCapabilitiesIfReady];
        assert(commands.count == 1);
        const uint8_t expectedGetCaps[] = {0x0A, 0x01, 0x00, 0x00, 0x03, 0x03};
        assert([commands.firstObject isEqualToData:BytesData(expectedGetCaps, sizeof(expectedGetCaps))]);

        // Also verify 8 kHz ADPCM CAPS_RESP is accepted cleanly
        const uint8_t caps8k[] = {0x0B, 0x01, 0x00, 0x01, 0x03, 0x00, 0x80};
        [helper handleControl:BytesData(caps8k, sizeof(caps8k))];
        assert(helper.capsVersion == 0x0100);
        assert(helper.codec == 0x01);
        assert(helper.frameSize == 128);
        assert([LastEventOfType(events, @"device_ready")[@"sampleRate"] integerValue] == 8000);

        helper.peripheral = nil;
        helper.commandCharacteristic = nil;
        [helper shutdown];
    }
}

// (s) Optional non-fatal DIS (0x180A) discovery/reads, locked IPC metadata across all
// G9N9N batches & GY3LE, hid_connected metadata, button_down/up source="hid", and 3B Report ID 1.
static void TestDISDiscoveryAndLockedIPCMetadata(void) {
    // 1. G9N9N 0x0110 / FW 26.2 vs FW 26.7 vs FW 26.0 vs 0x011B zhuhai_jieli via DIS
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);

        FakeCBPeripheral *remote = [FakeCBPeripheral peripheralWithName:@"Chromecast Remote"
                                                                  state:CBPeripheralStateConnected];
        [helper connectPeripheral:(CBPeripheral *)remote matchedViaATVV:YES];
        NSDictionary *bleConn = LastEventOfType(events, @"ble_connected");
        assert([bleConn[@"peripheralUuid"] isEqualToString:remote.identifier.UUIDString]);
        assert(remote.lastDiscoveredServiceUUIDs.count == 3);
        assert([remote.lastDiscoveredServiceUUIDs containsObject:[CBUUID UUIDWithString:DeviceInfoServiceUUID]]);

        FakeCBService *atvvSvc = [FakeCBService serviceWithUUIDString:ATVVServiceUUID];
        FakeCBService *disSvc = [FakeCBService serviceWithUUIDString:DeviceInfoServiceUUID];
        remote.services = @[atvvSvc, disSvc];
        [helper peripheral:(CBPeripheral *)remote didDiscoverServices:nil];
        assert(remote.discoverCharacteristicsCount == 2);

        const uint8_t pnp0110[] = {0x02, 0xD1, 0x18, 0x50, 0x94, 0x10, 0x01};
        FakeCBCharacteristic *cMfr = [FakeCBCharacteristic characteristicWithUUIDString:DISManufacturerNameUUID
                                                                                value:[@"Google Inc." dataUsingEncoding:NSUTF8StringEncoding]];
        FakeCBCharacteristic *cModel = [FakeCBCharacteristic characteristicWithUUIDString:DISModelNumberUUID
                                                                                  value:[@"A0" dataUsingEncoding:NSUTF8StringEncoding]];
        FakeCBCharacteristic *cFW262 = [FakeCBCharacteristic characteristicWithUUIDString:DISFirmwareRevisionUUID
                                                                                  value:[@"26.2" dataUsingEncoding:NSUTF8StringEncoding]];
        FakeCBCharacteristic *cHW = [FakeCBCharacteristic characteristicWithUUIDString:DISHardwareRevisionUUID
                                                                               value:[@"PVT/MP" dataUsingEncoding:NSUTF8StringEncoding]];
        FakeCBCharacteristic *cPnP = [FakeCBCharacteristic characteristicWithUUIDString:DISPnPIDUUID
                                                                                value:BytesData(pnp0110, sizeof(pnp0110))];
        disSvc.characteristics = @[cMfr, cModel, cFW262, cHW, cPnP];
        [helper peripheral:(CBPeripheral *)remote didDiscoverCharacteristicsForService:(CBService *)disSvc error:nil];
        assert(remote.readCharacteristicRequests.count == 5);

        for (FakeCBCharacteristic *ch in disSvc.characteristics) {
            [helper peripheral:(CBPeripheral *)remote didUpdateValueForCharacteristic:(CBCharacteristic *)ch error:nil];
        }
        NSDictionary *info262 = LastEventOfType(events, @"device_info");
        assert([info262[@"peripheralUuid"] isEqualToString:remote.identifier.UUIDString]);
        assert([info262[@"modelFamily"] isEqualToString:@"g9n9n"]);
        assert([info262[@"variant"] isEqualToString:@"g9n9n_native_26_2"]);
        assert([info262[@"manufacturer"] isEqualToString:@"Google Inc."]);
        assert([info262[@"modelNumber"] isEqualToString:@"A0"]);
        assert([info262[@"firmwareRevision"] isEqualToString:@"26.2"]);
        assert([info262[@"hardwareRevision"] isEqualToString:@"PVT/MP"]);
        assert([info262[@"vendorId"] unsignedIntValue] == 0x18D1);
        assert([info262[@"productId"] unsignedIntValue] == 0x9450);
        assert([info262[@"hidVersion"] unsignedIntValue] == 0x0110);
        assert([info262[@"requiresBtleLogRecovery"] boolValue] == NO);

        // Update FW to 26.7 -> requiresBtleLogRecovery = YES
        FakeCBCharacteristic *cFW267 = [FakeCBCharacteristic characteristicWithUUIDString:DISFirmwareRevisionUUID
                                                                                  value:[@"26.7" dataUsingEncoding:NSUTF8StringEncoding]];
        [helper peripheral:(CBPeripheral *)remote didUpdateValueForCharacteristic:(CBCharacteristic *)cFW267 error:nil];
        NSDictionary *info267 = LastEventOfType(events, @"device_info");
        assert([info267[@"variant"] isEqualToString:@"g9n9n_short_26_7"]);
        assert([info267[@"requiresBtleLogRecovery"] boolValue] == YES);

        // Update FW to 26.0 -> requiresBtleLogRecovery = YES
        FakeCBCharacteristic *cFW260 = [FakeCBCharacteristic characteristicWithUUIDString:DISFirmwareRevisionUUID
                                                                                  value:[@"26.0" dataUsingEncoding:NSUTF8StringEncoding]];
        [helper peripheral:(CBPeripheral *)remote didUpdateValueForCharacteristic:(CBCharacteristic *)cFW260 error:nil];
        NSDictionary *info260 = LastEventOfType(events, @"device_info");
        assert([info260[@"variant"] isEqualToString:@"g9n9n_short_26_0"]);
        assert([info260[@"requiresBtleLogRecovery"] boolValue] == YES);

        // DIS read error must be strictly non-fatal (no device_error emitted)
        NSError *disErr = [NSError errorWithDomain:@"DIS" code:1 userInfo:nil];
        [helper peripheral:(CBPeripheral *)remote didUpdateValueForCharacteristic:(CBCharacteristic *)cFW260 error:disErr];
        assert(CountEventsOfType(events, @"device_error") == 0);

        // ATVV CAPS_RESP emits device_ready with complete metadata
        const uint8_t caps160[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xA0, 0x00, 0x00};
        [helper handleControl:BytesData(caps160, sizeof(caps160))];
        NSDictionary *ready = LastEventOfType(events, @"device_ready");
        assert([ready[@"modelFamily"] isEqualToString:@"g9n9n"]);
        assert([ready[@"variant"] isEqualToString:@"g9n9n_short_26_0"]);
        assert([ready[@"protocolVersion"] isEqualToString:@"1.0"]);
        assert([ready[@"frameSize"] integerValue] == 160);
        assert([ready[@"requiresBtleLogRecovery"] boolValue] == YES);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 2. hid_connected payload contract + button_down/up source="hid" + 3B Report ID 1 + 0x0089 Input
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        KKGoogleRemoteProfile p;

        NSDictionary *hid0110 = [helper hidConnectedPayloadForVendorId:0x18D1
                                                             productId:0x9450
                                                         versionNumber:0x0110
                                                               product:@"Chromecast Remote"
                                                          manufacturer:@"Google Inc."
                                                            privileged:NO
                                                            profileOut:&p];
        assert([hid0110[@"vendorId"] unsignedIntValue] == 0x18D1);
        assert([hid0110[@"productId"] unsignedIntValue] == 0x9450);
        assert([hid0110[@"versionNumber"] unsignedIntValue] == 0x0110);
        assert([hid0110[@"product"] isEqualToString:@"Chromecast Remote"]);
        assert([hid0110[@"manufacturer"] isEqualToString:@"Google Inc."]);
        assert([hid0110[@"modelFamily"] isEqualToString:@"g9n9n"]);
        assert([hid0110[@"variant"] isEqualToString:@"g9n9n_0110"]);
        assert([hid0110[@"requiresBtleLogRecovery"] boolValue] == NO);
        assert(p.shouldSeizeHID == true);

        NSDictionary *hid011B = [helper hidConnectedPayloadForVendorId:0x18D1
                                                             productId:0x9450
                                                         versionNumber:0x011B
                                                               product:@"Chromecast Remote"
                                                          manufacturer:@"zhuhai_jieli"
                                                            privileged:YES
                                                            profileOut:&p];
        assert([hid011B[@"variant"] isEqualToString:@"g9n9n_jieli_011b"]);
        assert([hid011B[@"requiresBtleLogRecovery"] boolValue] == YES);
        assert(p.shouldSeizeHID == false);

        NSDictionary *hidGY3LE = [helper hidConnectedPayloadForVendorId:0x18D1
                                                              productId:0x9500
                                                          versionNumber:0x0100
                                                                product:@"Google TV Streamer Remote"
                                                           manufacturer:@"Google"
                                                             privileged:NO
                                                             profileOut:&p];
        assert([hidGY3LE[@"modelFamily"] isEqualToString:@"gy3le"]);
        assert([hidGY3LE[@"variant"] isEqualToString:@"gy3le_streamer"]);
        assert(p.shouldSeizeHID == false);

        // 3B Report ID 1 press & release include source="hid"
        const uint8_t r3Up[] = {0x01, 0x03, 0x00};
        const uint8_t r3Rel[] = {0x01, 0x00, 0x00};
        [helper handleReportID:0x01 data:BytesData(r3Up, sizeof(r3Up))];
        assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"03"]);
        assert([LastEventOfType(events, @"button_down")[@"source"] isEqualToString:@"hid"]);
        [helper handleReportID:0x01 data:BytesData(r3Rel, sizeof(r3Rel))];
        assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"03"]);
        assert([LastEventOfType(events, @"button_up")[@"source"] isEqualToString:@"hid"]);

        // Report ID 2 Consumer Usage 0x0089 -> "11" Input
        const uint8_t r2Input0089[] = {0x89, 0x00};
        const uint8_t r2Rel[] = {0x00, 0x00};
        [helper handleReportID:0x02 data:BytesData(r2Input0089, sizeof(r2Input0089))];
        assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"11"]);
        assert([LastEventOfType(events, @"button_down")[@"source"] isEqualToString:@"hid"]);
        [helper handleReportID:0x02 data:BytesData(r2Rel, sizeof(r2Rel))];
        assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"11"]);
        assert([LastEventOfType(events, @"button_up")[@"source"] isEqualToString:@"hid"]);

        [helper shutdown];
    }
}

// (t) 0x011B delayed zero-audio short-tap AUDIO_STOP (1.0-1.5s, 0 frames) cleanly reopens
// without incrementing micOpenRetryCount, and 60.6s silent audio cutoff triggers watchdog reopen.
static void TestJieLi011BDelayedZeroAudioShortTapAndSilentCutoffWatchdog(void) {
    // 1. Delayed zero-audio short-tap AUDIO_STOP (00 00 with 0 frames) after 04 03
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.reopenDelaySeconds = 0.015;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.200;

        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];
        assert(helper.remoteUsesDelayedHostOpenATVV == YES);

        const uint8_t voiceTap[] = {0x04, 0x03, 0x02, 0x01};
        [helper handleControl:BytesData(voiceTap, sizeof(voiceTap))];
        assert(CountEventsOfType(events, @"voice_press") == 1);
        assert(CountEventsOfType(events, @"voice_release") == 0);
        assert(helper.voiceButtonPressed == YES);
        [helper handleCommand:@{@"type": @"ensure_capture"}];
        SpinRunLoop(0.025);
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);

        // Simulate 1.28s elapsed since initial physical tap, 0 frames received, then 00 00 arrives.
        helper.lastVoicePressUptime = NSProcessInfo.processInfo.systemUptime - 1.28;
        const uint8_t delayedZeroStop[] = {0x00, 0x00};
        [helper handleControl:BytesData(delayedZeroStop, sizeof(delayedZeroStop))];
        assert(CountEventsOfType(events, @"voice_release") == 1);
        assert([LastEventOfType(events, @"voice_release")[@"shortTap"] boolValue] == YES);
        assert(helper.voiceButtonPressed == NO);
        assert(helper.micOpenRetryCount == 0);
        assert(helper.keepCaptureOpen == YES);
        assert(CountEventsOfType(events, @"mic_open_error") == 0);
        assert(CountCommandsStartingWith(commands, 0x0C) == 2); // cleanly reopened immediately

        [helper handleCommand:@{@"type": @"stop_capture"}];
        [helper shutdown];
    }

    // 2. 60.6s silent audio cutoff recovery when keepCaptureOpen == YES
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.reopenDelaySeconds = 0.015;
        helper.audioStallWatchdogIntervalSeconds = 0.045;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.250;

        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];
        assert(helper.hasSilent60sCutoffQuirk == YES);

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        const uint8_t hostOpenAck[] = {0x04, 0x00, 0x02, 0x00};
        [helper handleControl:BytesData(hostOpenAck, sizeof(hostOpenAck))];

        uint8_t adpcm[128];
        memset(adpcm, 0x44, sizeof(adpcm));
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 1);
        assert(helper.audioStallWatchdogTimer != nil);

        [commands removeAllObjects];
        // Stream goes silently dead (no AUDIO_STOP, simulating 60.6s hardware cutoff)
        SpinRunLoop(0.110);
        assert(CountEventsOfType(events, @"audio_stall_reopen_requested") == 1);
        assert(CountCommandsStartingWith(commands, 0x0D) == 1); // MIC_CLOSE sent to reset 60s timer
        assert(CountCommandsStartingWith(commands, 0x0C) == 1); // MIC_OPEN sent after reopenDelaySeconds
        assert(helper.keepCaptureOpen == YES);

        // Verify stop_capture cancels stall watchdog cleanly
        [commands removeAllObjects];
        [helper handleCommand:@{@"type": @"stop_capture"}];
        assert(helper.audioStallWatchdogTimer == nil);
        SpinRunLoop(0.080);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        [helper shutdown];
    }

    // 3. Proactive rollover: acked, un-acked, slow resume, user stop mid-gap, quiet pick.
    for (int mode = 0; mode < 5; mode++) {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.reopenDelaySeconds = 0.015;
        helper.coldMicOpenWatchdogIntervalSeconds = 0.020;
        helper.midCaptureReopenWatchdogIntervalSeconds = 0.150;
        helper.rolloverStopAckTimeoutSeconds = 0.040;
        helper.rolloverEarliestSeconds = mode == 4 ? 0.0 : 10.0;
        helper.rolloverLatestSeconds = mode == 4 ? 10.0 : 0.050;
        const uint8_t caps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        const uint8_t ack[] = {0x04, 0x00, 0x02, 0x00};
        const uint8_t stop[] = {0x00, 0x00};
        [helper handleControl:BytesData(caps, sizeof(caps))];
        [helper handleCommand:@{@"type": @"ensure_capture"}];
        [helper handleControl:BytesData(ack, sizeof(ack))];
        if (mode == 4) {
            int16_t loud[256], quiet[256];
            for (int i = 0; i < 256; i++) { loud[i] = i % 2 ? 4000 : -4000; quiet[i] = i % 2 ? 40 : -40; }
            for (int i = 0; i < 40; i++) [helper emitPCMSamples:loud count:256 sequence:0 inputRate:16000];
            assert(CountEventsOfType(events, @"audio_segment_rollover") == 0);
            for (int i = 0; i < 14; i++) [helper emitPCMSamples:quiet count:256 sequence:0 inputRate:16000];
            assert(CountEventsOfType(events, @"audio_segment_rollover") == 0);
            [helper emitPCMSamples:quiet count:256 sequence:0 inputRate:16000];
            assert(CountEventsOfType(events, @"audio_segment_rollover") == 1);
            [helper shutdown];
            continue;
        }
        uint8_t adpcm[128];
        memset(adpcm, 0x44, sizeof(adpcm));
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        [commands removeAllObjects];
        SpinRunLoop(0.060);
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_segment_rollover") == 1);
        assert(CountCommandsStartingWith(commands, 0x0D) == 1);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0); // wait for AUDIO_STOP
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];   // tail is kept, no second close
        assert(CountEventsOfType(events, @"audio_frame") == 3);
        assert(CountCommandsStartingWith(commands, 0x0D) == 1);
        if (mode == 3) {
            [helper handleCommand:@{@"type": @"stop_capture"}];
            [commands removeAllObjects];
            [helper handleControl:BytesData(stop, sizeof(stop))];
            SpinRunLoop(0.100);
            assert(CountCommandsStartingWith(commands, 0x0C) == 0); // never reopens after user stop
            assert(helper.midCaptureReopen == NO && helper.rolloverStopAckTimer == nil);
            [helper shutdown];
            continue;
        }
        if (mode != 1) [helper handleControl:BytesData(stop, sizeof(stop))];
        SpinRunLoop(mode == 1 ? 0.060 : 0.025);
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);
        [helper handleControl:BytesData(ack, sizeof(ack))];
        if (mode == 2) SpinRunLoop(0.100); // longer than the old cold budget (2 x 20 ms)
        assert(CountEventsOfType(events, @"mic_open_error") == 0);
        assert(helper.keepCaptureOpen == YES);
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 4);
        assert(helper.midCaptureReopen == NO);
        // Second segment also rolls over.
        SpinRunLoop(0.060);
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_segment_rollover") == 2);
        [helper handleCommand:@{@"type": @"stop_capture"}];
        [helper shutdown];
    }
}

// (u) Composite multi-interface HID removal switches active metadata without emitting
// hid_disconnected until the final matched interface is removed; unmatched removals are ignored.
static void TestCompositeHIDRemovalOnlyEmitsDisconnectWhenLastInterfaceRemoved(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    RemoteHelper *helper = MakeTestHelper(&events, nil);
    helper.hidDevicePresent = YES;

    IOHIDDeviceRef ifaceA = (IOHIDDeviceRef)(uintptr_t)0x1001;
    IOHIDDeviceRef ifaceB = (IOHIDDeviceRef)(uintptr_t)0x1002;
    IOHIDDeviceRef unrelated = (IOHIDDeviceRef)(uintptr_t)0x9999;

    NSValue *keyA = [NSValue valueWithPointer:ifaceA];
    NSValue *keyB = [NSValue valueWithPointer:ifaceB];
    NSDictionary *metaA = @{
        @"vendorId": @(0x18D1),
        @"productId": @(0x9450),
        @"versionNumber": @(0x011B),
        @"product": @"Chromecast Remote",
        @"manufacturer": @"zhuhai_jieli",
        @"privileged": @YES
    };
    NSDictionary *metaB = @{
        @"vendorId": @(0x18D1),
        @"productId": @(0x9450),
        @"versionNumber": @(0x0110),
        @"product": @"Chromecast Remote",
        @"manufacturer": @"Google Inc.",
        @"privileged": @NO
    };

    [helper.matchedHIDDevices addObject:keyA];
    [helper.matchedHIDDevices addObject:keyB];
    helper.matchedHIDMetadataByDevice[keyA] = metaA;
    helper.matchedHIDMetadataByDevice[keyB] = metaB;
    helper.hidVendorID = 0x18D1;
    helper.hidProductID = 0x9450;
    helper.hidVersionNumber = 0x011B;

    // 1. Removing an unrelated HID device must NOT emit hid_disconnected or alter state
    [helper handleRemovedHIDDevice:unrelated];
    assert(CountEventsOfType(events, @"hid_disconnected") == 0);
    assert(helper.matchedHIDDevices.count == 2);

    // 2. Removing one interface of a composite matched remote must NOT emit hid_disconnected
    //    and must switch active metadata to the remaining matched interface.
    [helper handleRemovedHIDDevice:ifaceA];
    assert(CountEventsOfType(events, @"hid_disconnected") == 0);
    assert(helper.matchedHIDDevices.count == 1);
    assert(helper.hidVersionNumber == 0x0110);
    assert([helper.hidManufacturerName isEqualToString:@"Google Inc."]);

    // 3. Removing the final matched interface emits hid_disconnected and clears metadata
    helper.hidDevicePresent = NO;
    [helper handleRemovedHIDDevice:ifaceB];
    assert(CountEventsOfType(events, @"hid_disconnected") == 1);
    assert(helper.matchedHIDDevices.count == 0);
    SpinRunLoop(0.020);
    assert(helper.hidVendorID == 0);
    assert(helper.hidProductID == 0);

    [helper shutdown];
}

// (v) 0x011B Hold-to-Talk stop-on-release vs short-tap hands-free protocol:
// (1) Short-tap (04 03 -> ensure_capture -> 0C 00 -> 04 00 -> 00 02 with 0 frames)
//     emits voice_release(shortTap:YES) and keeps capture streaming without extra 0C 00;
// (2) Hold-to-Talk (04 03 -> ensure_capture -> audio frames -> 00 02 on physical release)
//     emits voice_release without shortTap and schedules deferred reopen so stop_capture
//     cancels cleanly with ZERO extra 0C 00 writes.
static void TestJieLi011BShortTapAndHoldToTalkRelease(void) {
    // 1. Short-tap on 0x011B: 04 03 -> ensure_capture -> 0C 00 -> 04 00 -> 00 02 (0 frames)
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.reopenDelaySeconds = 0.015;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.200;

        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];
        assert(helper.remoteUsesDelayedHostOpenATVV == YES);

        const uint8_t voicePress[] = {0x04, 0x03, 0x02, 0x05};
        [helper handleControl:BytesData(voicePress, sizeof(voicePress))];
        assert(CountEventsOfType(events, @"voice_press") == 1);
        assert(CountEventsOfType(events, @"voice_release") == 0);
        assert(helper.voiceButtonPressed == YES);
        assert([LastEventOfType(events, @"audio_start")[@"delayedHostOpen"] boolValue] == YES);

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        SpinRunLoop(0.030);
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);

        const uint8_t hostOpenAck[] = {0x04, 0x00, 0x02, 0x00};
        [helper handleControl:BytesData(hostOpenAck, sizeof(hostOpenAck))];
        assert(helper.isStreaming == YES);
        assert(helper.delayedHostOpenAwaitingAudio == YES);

        const uint8_t staleStop[] = {0x00, 0x02};
        [helper handleControl:BytesData(staleStop, sizeof(staleStop))];
        assert(CountEventsOfType(events, @"voice_release") == 1);
        NSDictionary *rel = LastEventOfType(events, @"voice_release");
        assert([rel[@"shortTap"] boolValue] == YES);
        assert([rel[@"reason"] unsignedCharValue] == 0x02);
        assert(helper.voiceButtonPressed == NO);
        assert(helper.isStreaming == YES);
        assert(helper.keepCaptureOpen == YES);
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);

        uint8_t adpcm[128];
        memset(adpcm, 0x55, sizeof(adpcm));
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 1);
        [helper shutdown];
    }

    // 2. Hold-to-Talk on 0x011B (host-opened 04 00 path): 04 03 -> ensure_capture -> 0C 00 -> 04 00 -> audio -> 00 02 -> stop_capture
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.reopenDelaySeconds = 0.030;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.250;

        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];

        const uint8_t voicePress[] = {0x04, 0x03, 0x02, 0x06};
        [helper handleControl:BytesData(voicePress, sizeof(voicePress))];
        assert(CountEventsOfType(events, @"voice_press") == 1);
        assert(CountEventsOfType(events, @"voice_release") == 0);
        assert(helper.voiceButtonPressed == YES);

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        SpinRunLoop(0.045);
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);

        const uint8_t hostOpenAck[] = {0x04, 0x00, 0x02, 0x00};
        [helper handleControl:BytesData(hostOpenAck, sizeof(hostOpenAck))];

        uint8_t adpcm[128];
        memset(adpcm, 0x33, sizeof(adpcm));
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 2);
        assert(helper.voiceButtonPressed == YES);

        // User physically releases voice button -> 00 02 arrives after frames.
        [commands removeAllObjects];
        const uint8_t releaseStop[] = {0x00, 0x02};
        [helper handleControl:BytesData(releaseStop, sizeof(releaseStop))];
        assert(CountEventsOfType(events, @"voice_release") == 1);
        NSDictionary *rel = LastEventOfType(events, @"voice_release");
        assert(rel[@"shortTap"] == nil);
        assert(helper.voiceButtonPressed == NO);
        // Must NOT write synchronous 0C 00; must schedule deferred reopen instead.
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        assert(helper.reopenTimer != nil);

        // AppModel reacts to voice_release by sending stop_capture -> cancels reopenTimer with ZERO extra 0C 00!
        [helper handleCommand:@{@"type": @"stop_capture"}];
        assert(helper.reopenTimer == nil);
        SpinRunLoop(0.050);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        assert(CountCommandsStartingWith(commands, 0x0D) == 1);
        [helper shutdown];
    }

    // 3. Hold-to-Talk on direct 04 03 streaming path: 04 03 -> ensure_capture -> audio -> 00 02 -> stop_capture
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.reopenDelaySeconds = 0.030;

        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];

        const uint8_t voicePress[] = {0x04, 0x03, 0x02, 0x07};
        [helper handleControl:BytesData(voicePress, sizeof(voicePress))];
        [helper handleCommand:@{@"type": @"ensure_capture"}];

        uint8_t adpcm[128];
        memset(adpcm, 0x22, sizeof(adpcm));
        [helper decodeAudio:BytesData(adpcm, sizeof(adpcm))];
        assert(CountEventsOfType(events, @"audio_frame") == 1);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);

        const uint8_t releaseStop[] = {0x00, 0x02};
        [helper handleControl:BytesData(releaseStop, sizeof(releaseStop))];
        assert(CountEventsOfType(events, @"voice_release") == 1);
        assert(LastEventOfType(events, @"voice_release")[@"shortTap"] == nil);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        assert(helper.reopenTimer != nil);

        [helper handleCommand:@{@"type": @"stop_capture"}];
        SpinRunLoop(0.050);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        [helper shutdown];
    }
}

// (w) Cold host MIC_OPEN on 0x011B without physical press fails fast (<= 1 retry),
// whereas a recent physical press (< 3.0s) uses delayedHostOpenWatchdogIntervalSeconds.
static void TestJieLi011BColdMicOpenFailsFastWithoutPhysicalPress(void) {
    // 1. Cold ensure_capture (lastVoicePressUptime == 0): uses coldMicOpenWatchdogIntervalSeconds & max 1 retry
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        assert(fabs(helper.coldMicOpenWatchdogIntervalSeconds - 0.650) < 1e-6);
        helper.coldMicOpenWatchdogIntervalSeconds = 0.035;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.500;

        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];
        assert(helper.remoteUsesDelayedHostOpenATVV == YES);
        assert(helper.lastVoicePressUptime == 0);

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);

        // Wait long enough for 1 retry + failure (2 * 0.035s = 0.070s), well under 0.500s delayed interval.
        SpinRunLoop(0.140);
        assert(CountEventsOfType(events, @"mic_open_retry") == 1);
        assert(CountCommandsStartingWith(commands, 0x0C) == 2); // initial + 1 retry
        assert(CountEventsOfType(events, @"mic_open_error") == 1);
        assert(helper.keepCaptureOpen == NO);
        assert(helper.micOpenWatchdogTimer == nil);
        [helper shutdown];
    }

    // 2. Stale lastVoicePressUptime (>= 3.0s ago): also uses cold fast-fail path (<= 1 retry)
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.coldMicOpenWatchdogIntervalSeconds = 0.035;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.500;

        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];
        helper.lastVoicePressUptime = NSProcessInfo.processInfo.systemUptime - 3.5;

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        SpinRunLoop(0.140);
        assert(CountEventsOfType(events, @"mic_open_retry") == 1);
        assert(CountEventsOfType(events, @"mic_open_error") == 1);
        assert(helper.keepCaptureOpen == NO);
        [helper shutdown];
    }

    // 3. Recent physical press (< 3.0s): uses delayedHostOpenWatchdogIntervalSeconds (NOT cold interval)
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        helper.coldMicOpenWatchdogIntervalSeconds = 0.030;
        helper.delayedHostOpenWatchdogIntervalSeconds = 0.220;

        const uint8_t jieliCaps[] = {0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00};
        [helper handleControl:BytesData(jieliCaps, sizeof(jieliCaps))];
        helper.lastVoicePressUptime = NSProcessInfo.processInfo.systemUptime - 0.1;

        [helper handleCommand:@{@"type": @"ensure_capture"}];
        assert(CountCommandsStartingWith(commands, 0x0C) == 1);

        // Past 2x cold interval, still waiting for delayed physical press window -> 0 retries, 0 errors!
        SpinRunLoop(0.080);
        assert(CountEventsOfType(events, @"mic_open_retry") == 0);
        assert(CountEventsOfType(events, @"mic_open_error") == 0);
        assert(helper.keepCaptureOpen == YES);
        [helper shutdown];
    }
}

// (x) Held-modifier safety interrupter in set_escape_cancel:
// Strips synthetic held modifier flags (aggregate + side bit, unless opposite side is held)
// and emits keyboard_cancel_session(reason:"interrupted_held_modifier") on non-synthetic
// key-down or mouse-down, while leaving synthetic events untouched.
static void TestEscapeCancelHeldModifierSafetyInterrupter(void) {
    // 1. Non-synthetic key-down (Q) strips LeftCommand flags and emits interrupted_held_modifier
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        assert(helper.activeHeldModifierKeyCode == UINT16_MAX);

        [helper handleCommand:@{@"type": @"set_escape_cancel", @"enabled": @YES, @"heldModifierKey": @"LeftCommand"}];
        assert(helper.escapeCancelActive == YES);
        assert(helper.activeHeldModifierKeyCode == 0x37);

        // Synthetic event with kSyntheticKeyMarker must NOT be stripped or cancel session.
        CGEventRef synthQ = CGEventCreateKeyboardEvent(NULL, 0x0C, true);
        CGEventSetIntegerValueField(synthQ, kCGEventSourceUserData, kSyntheticKeyMarker);
        CGEventSetFlags(synthQ, (CGEventFlags)(kCGEventFlagMaskCommand | 0x0008));
        assert([helper handleKeyboardType:kCGEventKeyDown event:synthQ] == NO);
        assert((CGEventGetFlags(synthQ) & (kCGEventFlagMaskCommand | 0x0008)) == (kCGEventFlagMaskCommand | 0x0008));
        assert(helper.activeHeldModifierKeyCode == 0x37);
        assert(CountEventsOfType(events, @"keyboard_cancel_session") == 0);
        CFRelease(synthQ);

        // Non-synthetic Q key-down strips kCGEventFlagMaskCommand | 0x0008 and cancels session.
        CGEventRef keyQ = CGEventCreateKeyboardEvent(NULL, 0x0C, true);
        CGEventSetFlags(keyQ, (CGEventFlags)(kCGEventFlagMaskCommand | 0x0008 | kCGEventFlagMaskShift));
        assert([helper handleKeyboardType:kCGEventKeyDown event:keyQ] == NO);
        CGEventFlags afterFlags = CGEventGetFlags(keyQ);
        assert((afterFlags & kCGEventFlagMaskCommand) == 0);
        assert((afterFlags & 0x0008) == 0);
        assert((afterFlags & kCGEventFlagMaskShift) == kCGEventFlagMaskShift);
        assert(helper.activeHeldModifierKeyCode == UINT16_MAX);
        assert(CountEventsOfType(events, @"keyboard_cancel_session") == 1);
        assert([LastEventOfType(events, @"keyboard_cancel_session")[@"reason"] isEqualToString:@"interrupted_held_modifier"]);
        CFRelease(keyQ);
        [helper shutdown];
    }

    // 2. Non-synthetic left mouse-down strips LeftCommand flags and emits interrupted_held_modifier
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        [helper handleCommand:@{@"type": @"set_escape_cancel", @"enabled": @YES, @"heldModifierKey": @"LeftCommand"}];
        assert(helper.activeHeldModifierKeyCode == 0x37);

        CGEventRef mouseDown = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, CGPointMake(100, 100), kCGMouseButtonLeft);
        CGEventSetFlags(mouseDown, (CGEventFlags)(kCGEventFlagMaskCommand | 0x0008));
        assert([helper handleKeyboardType:kCGEventLeftMouseDown event:mouseDown] == NO);
        CGEventFlags afterFlags = CGEventGetFlags(mouseDown);
        assert((afterFlags & kCGEventFlagMaskCommand) == 0);
        assert((afterFlags & 0x0008) == 0);
        assert(helper.activeHeldModifierKeyCode == UINT16_MAX);
        assert(CountEventsOfType(events, @"keyboard_cancel_session") == 1);
        assert([LastEventOfType(events, @"keyboard_cancel_session")[@"reason"] isEqualToString:@"interrupted_held_modifier"]);
        CFRelease(mouseDown);
        [helper shutdown];
    }

    // 3. Opposite-side RightCommand (0x0010) physically held: strips only LeftCommand side bit (0x0008)
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        [helper handleCommand:@{@"type": @"set_escape_cancel", @"enabled": @YES, @"heldModifierKey": @"LeftCommand"}];

        CGEventRef keyW = CGEventCreateKeyboardEvent(NULL, 0x0D, true);
        CGEventSetFlags(keyW, (CGEventFlags)(kCGEventFlagMaskCommand | 0x0008 | 0x0010));
        assert([helper handleKeyboardType:kCGEventKeyDown event:keyW] == NO);
        CGEventFlags afterFlags = CGEventGetFlags(keyW);
        assert((afterFlags & 0x0008) == 0);
        assert((afterFlags & kCGEventFlagMaskCommand) == kCGEventFlagMaskCommand);
        assert((afterFlags & 0x0010) == 0x0010);
        assert(helper.activeHeldModifierKeyCode == UINT16_MAX);
        assert(CountEventsOfType(events, @"keyboard_cancel_session") == 1);
        CFRelease(keyW);

        // Non-modifier heldModifierKey and enabled:NO reset activeHeldModifierKeyCode to UINT16_MAX.
        [helper handleCommand:@{@"type": @"set_escape_cancel", @"enabled": @YES, @"heldModifierKey": @"Q"}];
        assert(helper.activeHeldModifierKeyCode == UINT16_MAX);
        [helper handleCommand:@{@"type": @"set_escape_cancel", @"enabled": @YES, @"heldModifierKey": @"LeftCommand"}];
        assert(helper.activeHeldModifierKeyCode == 0x37);
        [helper handleCommand:@{@"type": @"set_escape_cancel", @"enabled": @NO}];
        assert(helper.activeHeldModifierKeyCode == UINT16_MAX);
        [helper shutdown];
    }

    // 4. Physical Escape strips synthetic held modifier flags (plain Escape, not Cmd+Escape)
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        [helper handleCommand:@{@"type": @"set_escape_cancel", @"enabled": @YES, @"heldModifierKey": @"LeftCommand"}];
        assert(helper.activeHeldModifierKeyCode == 0x37);

        CGEventRef escDown = CGEventCreateKeyboardEvent(NULL, 0x35, true);
        CGEventSetFlags(escDown, (CGEventFlags)(kCGEventFlagMaskCommand | 0x0008));
        assert([helper handleKeyboardType:kCGEventKeyDown event:escDown] == NO);
        CGEventFlags afterFlags = CGEventGetFlags(escDown);
        assert((afterFlags & kCGEventFlagMaskCommand) == 0);
        assert((afterFlags & 0x0008) == 0);
        assert(helper.activeHeldModifierKeyCode == UINT16_MAX);
        assert(CountEventsOfType(events, @"keyboard_cancel_session") == 1);
        assert(LastEventOfType(events, @"keyboard_cancel_session")[@"reason"] == nil);
        CFRelease(escDown);
        [helper shutdown];
    }

    // 5. Configured non-modifier keyboard trigger (F8) falls through to stop/submit instead of cancelling
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        helper.keyboardConfig = @{
            @"enabled": @YES,
            @"key": @"F8",
            @"modifiers": @[],
            @"captureCancelOnly": @NO,
            @"passThrough": @NO
        };
        [helper handleCommand:@{@"type": @"set_escape_cancel", @"enabled": @YES, @"heldModifierKey": @"LeftCommand"}];
        assert(helper.activeHeldModifierKeyCode == 0x37);

        // Pressing F8 (0x64) with synthetic LeftCommand flags reaches keyboard_trigger_down cleanly.
        CGEventRef f8Down = CGEventCreateKeyboardEvent(NULL, 0x64, true);
        CGEventSetFlags(f8Down, (CGEventFlags)(kCGEventFlagMaskCommand | 0x0008));
        assert([helper handleKeyboardType:kCGEventKeyDown event:f8Down] == YES);
        assert(CountEventsOfType(events, @"keyboard_trigger_down") == 1);
        assert(CountEventsOfType(events, @"keyboard_cancel_session") == 0);
        assert(helper.activeHeldModifierKeyCode == 0x37);
        CFRelease(f8Down);

        // Other unrelated key (Q = 0x0C) is still intercepted, stripped, and cancels session.
        CGEventRef keyQ = CGEventCreateKeyboardEvent(NULL, 0x0C, true);
        CGEventSetFlags(keyQ, (CGEventFlags)(kCGEventFlagMaskCommand | 0x0008));
        assert([helper handleKeyboardType:kCGEventKeyDown event:keyQ] == NO);
        assert((CGEventGetFlags(keyQ) & (kCGEventFlagMaskCommand | 0x0008)) == 0);
        assert(CountEventsOfType(events, @"keyboard_cancel_session") == 1);
        assert([LastEventOfType(events, @"keyboard_cancel_session")[@"reason"] isEqualToString:@"interrupted_held_modifier"]);
        assert(helper.activeHeldModifierKeyCode == UINT16_MAX);
        CFRelease(keyQ);
        [helper shutdown];
    }
}

static void TestRemappedVoiceKeyGateAndATVVButtonEvents(void) {
    // 1. set_voice_key_enabled: NO gates ATVV 04 03 -> button_down("09", source="atvv")
    //    and 00 02 -> button_up("09", source="atvv") with zero voice_press / audio_start.
    {
        NSMutableArray<NSDictionary *> *events = nil;
        NSMutableArray<NSData *> *commands = nil;
        RemoteHelper *helper = MakeTestHelper(&events, &commands);
        assert(helper.voiceKeyCaptureEnabled == YES);
        assert(helper.remappedATVVVoiceDown == NO);

        [helper handleCommand:@{@"type": @"set_voice_key_enabled", @"enabled": @NO}];
        assert(helper.voiceKeyCaptureEnabled == NO);

        const uint8_t audioStartVoice[] = {0x04, 0x03, 0x02, 0x05};
        [helper handleControl:BytesData(audioStartVoice, sizeof(audioStartVoice))];

        assert(CountEventsOfType(events, @"voice_press") == 0);
        assert(CountEventsOfType(events, @"audio_start") == 0);
        assert(CountEventsOfType(events, @"capture_probe_started") == 0);
        assert(CountEventsOfType(events, @"button_down") == 1);
        NSDictionary *downEvent = LastEventOfType(events, @"button_down");
        assert([downEvent[@"buttonId"] isEqualToString:@"09"]);
        assert([downEvent[@"source"] isEqualToString:@"atvv"]);
        assert(helper.remappedATVVVoiceDown == YES);
        assert(helper.isStreaming == NO);
        assert(CountCommandsStartingWith(commands, 0x0D) == 1);

        const uint8_t audioStop[] = {0x00, 0x02};
        [helper handleControl:BytesData(audioStop, sizeof(audioStop))];

        assert(CountEventsOfType(events, @"button_up") == 1);
        NSDictionary *upEvent = LastEventOfType(events, @"button_up");
        assert([upEvent[@"buttonId"] isEqualToString:@"09"]);
        assert([upEvent[@"source"] isEqualToString:@"atvv"]);
        assert(CountEventsOfType(events, @"voice_release") == 0);
        assert(CountEventsOfType(events, @"audio_stop") == 0);
        assert(helper.remappedATVVVoiceDown == NO);

        // 2. START_SEARCH (0x08) when disabled also emits button_down("09", source="atvv") without opening mic.
        [events removeAllObjects];
        [commands removeAllObjects];
        const uint8_t startSearch[] = {0x08};
        [helper handleControl:BytesData(startSearch, sizeof(startSearch))];
        assert(CountEventsOfType(events, @"voice_press") == 0);
        assert(CountEventsOfType(events, @"start_search") == 0);
        assert(CountCommandsStartingWith(commands, 0x0C) == 0);
        assert(CountEventsOfType(events, @"button_down") == 1);
        assert([LastEventOfType(events, @"button_down")[@"buttonId"] isEqualToString:@"09"]);
        assert([LastEventOfType(events, @"button_down")[@"source"] isEqualToString:@"atvv"]);

        [helper handleControl:BytesData(audioStop, sizeof(audioStop))];
        assert(CountEventsOfType(events, @"button_up") == 1);
        assert([LastEventOfType(events, @"button_up")[@"buttonId"] isEqualToString:@"09"]);
        assert([LastEventOfType(events, @"button_up")[@"source"] isEqualToString:@"atvv"]);

        // 3. While keepCaptureOpen is YES (e.g. recording via another trigger), remapped 04 03
        //    emits button_down("09") without closing the active microphone.
        [events removeAllObjects];
        [commands removeAllObjects];
        helper.keepCaptureOpen = YES;
        helper.isStreaming = YES;
        [helper handleControl:BytesData(audioStartVoice, sizeof(audioStartVoice))];
        assert(CountEventsOfType(events, @"button_down") == 1);
        assert(CountCommandsStartingWith(commands, 0x0D) == 0);
        assert(helper.isStreaming == YES);
        helper.keepCaptureOpen = NO;

        // 4. Re-enabling set_voice_key_enabled: YES restores normal 04 03 -> voice_press + audio_start.
        [events removeAllObjects];
        [commands removeAllObjects];
        helper.remappedATVVVoiceDown = NO;
        helper.isStreaming = NO;
        [helper handleCommand:@{@"type": @"set_voice_key_enabled", @"enabled": @YES}];
        assert(helper.voiceKeyCaptureEnabled == YES);
        [helper handleControl:BytesData(audioStartVoice, sizeof(audioStartVoice))];
        assert(CountEventsOfType(events, @"voice_press") == 1);
        assert(CountEventsOfType(events, @"audio_start") == 1);
        assert(CountEventsOfType(events, @"button_down") == 0);

        [helper shutdown];
    }
}

static void TestOpenAppFocusAcceptsAnyBundleIDAndExpandedActions(void) {
    // 1. openAppFocus: accepts non-ChatGPT bundle IDs (no old ChatGPT-only error).
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);

        [helper postTarget:@"openAppFocus:com.anthropic.claudefordesktop.nonexistent.test"];
        assert(CountEventsOfType(events, @"action_error") == 1);
        NSString *msg = LastEventOfType(events, @"action_error")[@"message"];
        assert(msg != nil);
        assert([msg rangeOfString:@"只支持 ChatGPT"].location == NSNotFound);
        assert([msg rangeOfString:@"找不到应用"].location != NSNotFound);

        // Empty bundle ID is rejected cleanly as invalid.
        [events removeAllObjects];
        [helper postTarget:@"openAppFocus:"];
        assert(CountEventsOfType(events, @"action_error") == 1);
        assert([LastEventOfType(events, @"action_error")[@"message"] rangeOfString:@"无效"].location != NSNotFound);

        // Invalid openURL: without scheme emits action_error.
        [events removeAllObjects];
        [helper postTarget:@"openURL:not-a-url-without-scheme"];
        assert(CountEventsOfType(events, @"action_error") == 1);

        [helper shutdown];
    }

    // 2. Expanded postTarget: shortcuts, typeTextOnly (no Return), and hold passthrough cleanup on shutdown.
    {
        NSMutableArray<NSDictionary *> *events = nil;
        RemoteHelper *helper = MakeTestHelper(&events, nil);
        NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
        helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
            [postedKeys addObject:@{@"keyCode": @(keyCode), @"down": @(down), @"flags": @(flags)}];
        };

        [helper postTarget:@"commandReturn"];
        assert(postedKeys.count == 2);
        assert([postedKeys[0][@"keyCode"] unsignedShortValue] == 0x24);
        assert(([postedKeys[0][@"flags"] unsignedLongLongValue] & kCGEventFlagMaskCommand) != 0);

        [postedKeys removeAllObjects];
        [helper postTarget:@"screenshot"];
        assert(postedKeys.count == 2);
        assert([postedKeys[0][@"keyCode"] unsignedShortValue] == 0x15);
        assert(([postedKeys[0][@"flags"] unsignedLongLongValue] & (kCGEventFlagMaskCommand | kCGEventFlagMaskShift)) ==
               (kCGEventFlagMaskCommand | kCGEventFlagMaskShift));

        [postedKeys removeAllObjects];
        [helper postTarget:@"forwardDelete"];
        assert(postedKeys.count == 2);
        assert([postedKeys[0][@"keyCode"] unsignedShortValue] == 0x75);

        // typeTextOnly types without Return (0x24) and emits action_done asynchronously (no main-thread usleep).
        [postedKeys removeAllObjects];
        [events removeAllObjects];
        [helper handleCommand:@{@"type": @"post_key", @"target": @"typeTextOnly", @"text": @"ok"}];
        SpinRunLoop(0.03);
        assert(CountEventsOfType(events, @"action_done") == 1);
        for (NSDictionary *entry in postedKeys) {
            assert([entry[@"keyCode"] unsignedShortValue] != 0x24);
        }

        // typeTextAndEnter types and presses Return (0x24) asynchronously via dispatch_after.
        [postedKeys removeAllObjects];
        [events removeAllObjects];
        [helper handleCommand:@{@"type": @"post_key", @"target": @"typeTextAndEnter", @"text": @"a"}];
        assert(CountEventsOfType(events, @"action_done") == 0);
        SpinRunLoop(0.08);
        assert(CountEventsOfType(events, @"action_done") == 1);
        BOOL sawReturn = NO;
        for (NSDictionary *entry in postedKeys) {
            if ([entry[@"keyCode"] unsignedShortValue] == 0x24) sawReturn = YES;
        }
        assert(sawReturn == YES);

        // typeTextOnly rejects control/newline chars.
        [events removeAllObjects];
        [helper handleCommand:@{@"type": @"post_key", @"target": @"typeTextOnly", @"text": @"line1\nline2"}];
        assert(CountEventsOfType(events, @"action_error") == 1);

        // Direct hold passthrough tracks held keys and releases on shutdown.
        [postedKeys removeAllObjects];
        [helper handleCommand:@{@"type": @"post_key_down", @"target": @"space"}];
        [helper handleCommand:@{@"type": @"post_key_down", @"target": @"arrowRight"}];
        assert(helper.heldPassthroughKeyCodes.count == 2);
        [helper handleCommand:@{@"type": @"post_key_up", @"target": @"space"}];
        assert(helper.heldPassthroughKeyCodes.count == 1);
        assert([helper.heldPassthroughKeyCodes containsObject:@0x7C]);

        [postedKeys removeAllObjects];
        [helper shutdown];
        assert(helper.heldPassthroughKeyCodes.count == 0);
        assert(postedKeys.count == 1);
        assert([postedKeys[0][@"keyCode"] unsignedShortValue] == 0x7C);
        assert([postedKeys[0][@"down"] boolValue] == NO);
    }
}

static KKRemotePeripheralContext *AttachReadyFakeRemote(
    RemoteHelper *helper,
    NSString *name,
    FakeCBPeripheral **outPeripheral
) {
    FakeCBPeripheral *peripheral = [FakeCBPeripheral peripheralWithName:name state:CBPeripheralStateConnected];
    FakeCBCharacteristic *cmdChar = [FakeCBCharacteristic characteristicWithUUIDString:ATVVCommandUUID value:nil];
    cmdChar.properties = CBCharacteristicPropertyWriteWithoutResponse;
    NSString *uuidKey = NormalizedUUIDString(peripheral.identifier.UUIDString);
    KKRemotePeripheralContext *ctx = [helper ensureContextForUUID:uuidKey];
    ctx.peripheral = (CBPeripheral *)peripheral;
    ctx.commandCharacteristic = (CBCharacteristic *)cmdChar;
    ctx.capsVersion = KK_ATVV_VERSION_1_0;
    ctx.codec = KK_ATVV_CODEC_ADPCM_16K;
    ctx.frameSize = 134;
    if (outPeripheral) *outPeripheral = peripheral;
    return ctx;
}

static void TestMultiRemoteProbeFailDisconnectAndRemappedIsolation(void) {
    // 1. Probe timeout bound to Remote A closes ONLY Remote A even after Remote B becomes active.
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.captureProbeTimeoutSeconds = 0.030;

        FakeCBPeripheral *remoteA = nil;
        FakeCBPeripheral *remoteB = nil;
        KKRemotePeripheralContext *ctxA = AttachReadyFakeRemote(helper, @"Remote A", &remoteA);
        KKRemotePeripheralContext *ctxB = AttachReadyFakeRemote(helper, @"Remote B", &remoteB);
        [helper activateContext:ctxA];

        const uint8_t voiceStartA[] = {0x04, 0x03, 0x02, 0x05};
        [helper handleControl:BytesData(voiceStartA, sizeof(voiceStartA)) forContext:ctxA];
        assert(ctxA.isStreaming == YES);
        assert([helper.probePeripheralUUID isEqualToString:ctxA.uuidKey]);

        // Remote B becomes active before Remote A's probe expires.
        [helper activateContext:ctxB];
        assert([helper.activePeripheralUUID isEqualToString:ctxB.uuidKey]);
        [remoteA.writtenValues removeAllObjects];
        [remoteB.writtenValues removeAllObjects];

        SpinRunLoop(0.060);

        assert(CountCommandsStartingWith(remoteA.writtenValues, 0x0D) == 1);
        assert(CountCommandsStartingWith(remoteB.writtenValues, 0x0D) == 0);
        assert(ctxA.isStreaming == NO);
        assert([helper.activePeripheralUUID isEqualToString:ctxB.uuidKey]);
        assert(CountEventsOfType(events, @"capture_probe_timeout") == 1);
        assert([LastEventOfType(events, @"capture_probe_timeout")[@"peripheralUuid"] isEqualToString:ctxA.uuidKey]);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 2. Disconnecting Remote A cancels its pending probe and never copies pre-reset self ATVV state back into wiped ctxA.
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);
        helper.captureProbeTimeoutSeconds = 0.030;

        FakeCBPeripheral *remoteA = nil;
        FakeCBPeripheral *remoteB = nil;
        KKRemotePeripheralContext *ctxA = AttachReadyFakeRemote(helper, @"Remote A", &remoteA);
        KKRemotePeripheralContext *ctxB = AttachReadyFakeRemote(helper, @"Remote B", &remoteB);
        // Simulate HID device keeping ctxA in remoteContextsByUUID after BLE disconnect.
        [ctxA.hidDeviceKeys addObject:[NSValue valueWithPointer:(void *)0xCAFE01]];
        ctxA.hadHIDDevice = YES;

        [helper activateContext:ctxA];
        const uint8_t voiceStartA[] = {0x04, 0x03, 0x02, 0x06};
        [helper handleControl:BytesData(voiceStartA, sizeof(voiceStartA)) forContext:ctxA];
        assert(helper.isStreaming == YES);
        assert(helper.capsVersion == KK_ATVV_VERSION_1_0);

        // Disconnect Remote A while it is active -> promotes Remote B without copying old self ATVV back into ctxA.
        remoteA.state = CBPeripheralStateDisconnected;
        [helper centralManager:(CBCentralManager *)central didDisconnectPeripheral:(CBPeripheral *)remoteA error:nil];

        assert([helper.activePeripheralUUID isEqualToString:ctxB.uuidKey]);
        assert(ctxA.capsVersion == 0);
        assert(ctxA.isStreaming == NO);
        assert(ctxA.codec == 0);
        assert(helper.probePeripheralUUID == nil);

        SpinRunLoop(0.060);
        assert(CountEventsOfType(events, @"capture_probe_timeout") == 0);
        assert(CountEventsOfType(events, @"mic_open_error") == 0);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 3. ensure_capture switching from Remote A to Remote B closes Remote A first, and failActiveCaptureWithCode: clears capturingPeripheralUUID & syncs active ctx.
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);

        FakeCBPeripheral *remoteA = nil;
        FakeCBPeripheral *remoteB = nil;
        KKRemotePeripheralContext *ctxA = AttachReadyFakeRemote(helper, @"Remote A", &remoteA);
        KKRemotePeripheralContext *ctxB = AttachReadyFakeRemote(helper, @"Remote B", &remoteB);

        [helper handleCommand:@{@"type": @"ensure_capture", @"peripheralUuid": ctxA.uuidKey}];
        assert([helper.capturingPeripheralUUID isEqualToString:ctxA.uuidKey]);
        helper.isStreaming = YES;
        ctxA.streamID = 0x09;
        helper.streamID = 0x09;
        [remoteA.writtenValues removeAllObjects];
        [remoteB.writtenValues removeAllObjects];

        // Switch capture directly to Remote B while keepCaptureOpen == YES.
        [helper handleCommand:@{@"type": @"ensure_capture", @"peripheralUuid": ctxB.uuidKey}];
        assert(CountCommandsStartingWith(remoteA.writtenValues, 0x0D) == 1);
        assert(ctxA.isStreaming == NO);
        assert([helper.capturingPeripheralUUID isEqualToString:ctxB.uuidKey]);
        assert([helper.activePeripheralUUID isEqualToString:ctxB.uuidKey]);

        // failActiveCaptureWithCode: clears capturingPeripheralUUID and syncs active ctxB.
        helper.isStreaming = YES;
        ctxB.isStreaming = YES;
        [helper failActiveCaptureWithCode:42 message:@"failed"];
        assert(helper.capturingPeripheralUUID == nil);
        assert(helper.keepCaptureOpen == NO);
        assert(helper.isStreaming == NO);
        assert(ctxB.isStreaming == NO);
        assert(CountEventsOfType(events, @"mic_open_error") == 1);

        CleanupBLETestHelper(helper, suiteName);
    }

    // 4. activateContext: on already-active ctx keeps live self ATVV state, remappedATVVVoiceDown stays per-ctx,
    //    and releasePeripheralForSystemPairingIfNeeded preserves BLE-only remotes.
    {
        FakeCBCentralManager *central = nil;
        NSMutableArray<NSDictionary *> *events = nil;
        NSString *suiteName = nil;
        RemoteHelper *helper = MakeBLETestHelper(&central, &events, &suiteName);

        FakeCBPeripheral *remoteA = nil;
        FakeCBPeripheral *remoteB = nil;
        KKRemotePeripheralContext *ctxA = AttachReadyFakeRemote(helper, @"Remote A", &remoteA);
        KKRemotePeripheralContext *ctxB = AttachReadyFakeRemote(helper, @"Remote B", &remoteB);
        ctxA.hadHIDDevice = YES;
        ctxB.hadHIDDevice = NO; // BLE-only remote

        [helper activateContext:ctxA];
        helper.isStreaming = YES;
        helper.audioFrameCount = 17;
        ctxA.isStreaming = NO;
        ctxA.audioFrameCount = 0;

        // Re-activating same context must keep live self state and sync self -> ctxA.
        [helper activateContext:ctxA];
        assert(helper.isStreaming == YES);
        assert(helper.audioFrameCount == 17);
        assert(ctxA.isStreaming == YES);
        assert(ctxA.audioFrameCount == 17);
        helper.isStreaming = NO;
        ctxA.isStreaming = NO;

        // Remapped voice key stays exclusively on ctxA across context switches.
        [helper handleCommand:@{@"type": @"set_voice_key_enabled", @"enabled": @NO}];
        const uint8_t voiceDown[] = {0x04, 0x03, 0x02, 0x05};
        [helper handleControl:BytesData(voiceDown, sizeof(voiceDown)) forContext:ctxA];
        assert(ctxA.remappedATVVVoiceDown == YES);
        assert(ctxB.remappedATVVVoiceDown == NO);

        [helper activateContext:ctxB];
        assert(ctxA.remappedATVVVoiceDown == YES);
        assert(ctxB.remappedATVVVoiceDown == NO);

        const uint8_t voiceUp[] = {0x00, 0x02};
        [helper handleControl:BytesData(voiceUp, sizeof(voiceUp)) forContext:ctxA];
        assert(ctxA.remappedATVVVoiceDown == NO);
        assert(CountEventsOfType(events, @"button_up") == 1);

        // releasePeripheralForSystemPairingIfNeeded only disconnects HID-backed ctxA, NOT BLE-only ctxB.
        [central.cancelRequests removeAllObjects];
        [helper activateContext:ctxA];
        [helper releasePeripheralForSystemPairingIfNeeded];
        assert([central.cancelRequests containsObject:remoteA]);
        assert(![central.cancelRequests containsObject:remoteB]);
        assert(helper.remoteContextsByUUID[ctxA.uuidKey] == nil);
        assert(helper.remoteContextsByUUID[ctxB.uuidKey] == ctxB);
        assert([helper.activePeripheralUUID isEqualToString:ctxB.uuidKey]);

        CleanupBLETestHelper(helper, suiteName);
    }
}

static void TestSecurityOpenURLAndOpenFileRejection(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    RemoteHelper *helper = MakeTestHelper(&events, nil);

    NSArray<NSString *> *blockedURLs = @[
        @"openURL:file:///etc/passwd",
        @"openURL:FILE:///Applications/Calculator.app",
        @"openURL:javascript:alert(1)",
        @"openURL:data:text/html,<h1>x</h1>",
        @"openURL:smb://server/share",
        @"openURL:afp://server/share",
        @"openURL:nfs://server/share",
        @"openURL:vnc://localhost:5900",
        @"openURL:ssh://user@localhost"
    ];
    for (NSString *target in blockedURLs) {
        [events removeAllObjects];
        [helper postTarget:target];
        assert(CountEventsOfType(events, @"action_error") == 1);
        assert(CountEventsOfType(events, @"action_done") == 0);
    }

    // openFile: rejects control characters (\r, \0) and executable script extensions.
    NSArray<NSString *> *blockedFiles = @[
        @"openFile:/tmp/bad\rname.txt",
        [@"openFile:/tmp/bad" stringByAppendingString:@"\0name.txt"],
        @"openFile:/tmp/evil.command",
        @"openFile:/tmp/evil.tool",
        @"openFile:/tmp/evil.terminal",
        @"openFile:/tmp/evil.workflow"
    ];
    for (NSString *target in blockedFiles) {
        [events removeAllObjects];
        [helper postTarget:target];
        assert(CountEventsOfType(events, @"action_error") == 1);
        assert(CountEventsOfType(events, @"action_done") == 0);
    }

    // Symlink to a .command file must also be rejected after resolving symlinks.
    NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"kkmic-sec-test-%@", [NSUUID UUID].UUIDString]];
    NSFileManager *fm = [NSFileManager defaultManager];
    assert([fm createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:nil]);
    NSString *scriptPath = [tmpDir stringByAppendingPathComponent:@"run.command"];
    NSString *symlinkPath = [tmpDir stringByAppendingPathComponent:@"innocent.txt"];
    assert([@"#!/bin/sh\necho hi\n" writeToFile:scriptPath atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert([fm createSymbolicLinkAtPath:symlinkPath withDestinationPath:scriptPath error:nil]);

    [events removeAllObjects];
    [helper postTarget:[@"openFile:" stringByAppendingString:symlinkPath]];
    assert(CountEventsOfType(events, @"action_error") == 1);
    assert(CountEventsOfType(events, @"action_done") == 0);

    [fm removeItemAtPath:tmpDir error:nil];
    [helper shutdown];
}

static void TestMalformedJSONCommandsAndShortcutSafety(void) {
    NSMutableArray<NSDictionary *> *events = nil;
    RemoteHelper *helper = MakeTestHelper(&events, nil);
    NSMutableArray<NSDictionary *> *postedKeys = [NSMutableArray array];
    helper.onPostKeyCode = ^(uint16_t keyCode, BOOL down, CGEventFlags flags) {
        [postedKeys addObject:@{@"keyCode": @(keyCode), @"down": @(down), @"flags": @(flags)}];
    };

    // Malformed / non-string type or non-dict commands must never throw.
    [helper handleCommand:(NSDictionary *)@"not-a-dict"];
    [helper handleCommand:@{@"type": @123}];
    [helper handleCommand:@{@"type": [NSNull null]}];
    [helper handleCommand:@{@"type": @[@"configure"]}];

    // Malformed configure fields.
    [helper handleCommand:@{
        @"type": @"configure",
        @"config": @{
            @"hidSource": @99,
            @"keyboardTrigger": @{
                @"enabled": @"yes",
                @"key": @123,
                @"modifiers": @"command",
                @"passThrough": @YES,
                @"captureCancelOnly": [NSNull null]
            }
        }
    }];
    assert(CountEventsOfType(events, @"keyboard_trigger_error") == 1);

    // Malformed set_voice_key_enabled & set_escape_cancel.
    [helper handleCommand:@{
        @"type": @"set_voice_key_enabled",
        @"enabled": [NSNull null],
        @"standardEnabled": @"no",
        @"jieli011bEnabled": @[@NO]
    }];
    assert(helper.voiceKeyCaptureEnabled == YES);
    assert(helper.hasPerProfileVoiceKeyGate == NO);

    [helper handleCommand:@{
        @"type": @"set_escape_cancel",
        @"enabled": @"true",
        @"heldModifierKey": @999
    }];
    assert(helper.escapeCancelActive == NO);

    // Malformed post_key: non-number keyCode, negative keyCode, >127 keyCode, non-string target.
    [postedKeys removeAllObjects];
    [helper handleCommand:@{@"type": @"post_key", @"target": @42}];
    [helper handleCommand:@{@"type": @"post_key", @"keyCode": @"36"}];
    [helper handleCommand:@{@"type": @"post_key", @"keyCode": @(-1)}];
    [helper handleCommand:@{@"type": @"post_key", @"keyCode": @128}];
    [helper handleCommand:@{@"type": @"post_key", @"keyCode": @65535}];
    assert(postedKeys.count == 0);

    // Valid keyCode 0..127 with mixed-type modifiers filters non-strings safely.
    [helper handleCommand:@{@"type": @"post_key", @"keyCode": @0x24, @"modifiers": @[@123, @"cmd", [NSNull null]]}];
    assert(postedKeys.count == 2);
    assert([postedKeys[0][@"keyCode"] unsignedShortValue] == 0x24);
    assert(([postedKeys[0][@"flags"] unsignedLongLongValue] & kCGEventFlagMaskCommand) != 0);

    // postSnapNoteGlobalNewNoteShortcut: rejects unknown key without posting dangling modifiers.
    [postedKeys removeAllObjects];
    [helper postSnapNoteGlobalNewNoteShortcut:@"shortcut:cmd+alt:UNKNOWN_KEY"];
    assert(postedKeys.count == 0);

    // postUnicodeChunk: rejects >16 UTF-16 code units cleanly.
    assert([helper postUnicodeChunk:@"0123456789abcdefX"] == NO);

    [helper shutdown];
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
        TestThirdPartyATVVAdvertisementAcceptedWhenHIDPresent();
        TestConnectedPeripheralATVVQueryAcceptedWithNonStandardName();
        TestRememberedATVVPeripheralAndServiceVerification();
        TestUnrelatedPeripheralRejectedWhenHIDPresent();
        TestBLEUnlockedForGoogleLookalikesWhenHIDAbsent();
        TestAppSwitcherCancelPostsTrailingEscapeKeyUp();
        TestHIDPrivilegedInputClassification();
        TestDelayedHostOpenATVVCloneFlow();
        TestVariantBHIDReportAndUsageValueDecoding();
        TestVariantA10ByteCapabilitiesAndGetCapsBytes();
        TestDISDiscoveryAndLockedIPCMetadata();
        TestJieLi011BDelayedZeroAudioShortTapAndSilentCutoffWatchdog();
        TestCompositeHIDRemovalOnlyEmitsDisconnectWhenLastInterfaceRemoved();
        TestJieLi011BShortTapAndHoldToTalkRelease();
        TestJieLi011BColdMicOpenFailsFastWithoutPhysicalPress();
        TestEscapeCancelHeldModifierSafetyInterrupter();
        TestRemappedVoiceKeyGateAndATVVButtonEvents();
        TestOpenAppFocusAcceptsAnyBundleIDAndExpandedActions();
        TestMultiRemoteProbeFailDisconnectAndRemappedIsolation();
        TestSecurityOpenURLAndOpenFileRejection();
        TestMalformedJSONCommandsAndShortcutSafety();
        puts("PASS: helper settle reopen, watchdog retries, timer invalidation, 0x08->0x04 press, cold-start HID wake, unlocked ATVV BLE matching, exclusions, DIS metadata IPC, App Switcher Escape release, HID seize fallback, Variant A/B/3B HID decoding, 8k/16k CAPS, adaptive zero-delay Variant B voice flow, 0x011B delayed short-tap, hold-to-talk release, cold MIC_OPEN fast-fail, held-modifier safety interrupter, silent cutoff recovery, composite HID removal, remapped voice key gate, AX openAppFocus/expanded actions, multi-remote isolation, openURL/openFile security, and malformed JSON safety");
    }
    return 0;
}
