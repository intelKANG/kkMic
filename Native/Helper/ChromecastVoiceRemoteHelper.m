#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/hid/IOHIDManager.h>
#import <IOKit/hid/IOHIDKeys.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#import "ATVVADPCM.h"
#import "ModifierEdges.h"
#import "ATVVCaptureGate.h"
#import "GoogleRemoteProfiles.h"
#import <unistd.h>
#import <signal.h>
#import <errno.h>
#import <math.h>

static NSString * const ATVVServiceUUID = @"AB5E0001-5A21-4F05-BC7D-AF01F617B664";
static NSString * const ATVVCommandUUID = @"AB5E0002-5A21-4F05-BC7D-AF01F617B664";
static NSString * const ATVVAudioUUID = @"AB5E0003-5A21-4F05-BC7D-AF01F617B664";
static NSString * const ATVVControlUUID = @"AB5E0004-5A21-4F05-BC7D-AF01F617B664";
static NSString * const BatteryServiceUUID = @"180F";
static NSString * const BatteryLevelUUID = @"2A19";
static NSString * const DeviceInfoServiceUUID = @"180A";
static NSString * const DISManufacturerNameUUID = @"2A29";
static NSString * const DISModelNumberUUID = @"2A24";
static NSString * const DISFirmwareRevisionUUID = @"2A26";
static NSString * const DISHardwareRevisionUUID = @"2A27";
static NSString * const DISPnPIDUUID = @"2A50";
static NSString * const kLastChromecastPeripheralUUIDKey = @"lastChromecastPeripheralUUID";
static NSString * const kLastChromecastPeripheralATVVVerifiedUUIDKey = @"lastChromecastPeripheralATVVVerifiedUUID";
static NSString * const kKnownChromecastPeripheralUUIDsKey = @"knownChromecastPeripheralUUIDs";
static NSString * const kKnownChromecastPeripheralATVVVerifiedUUIDsKey = @"knownChromecastPeripheralATVVVerifiedUUIDs";
static const int kRemoteVendorID = 0x18D1;
static const int kRemoteProductID = 0x9450;
static const int64_t kSyntheticKeyMarker = 0x4B4B4D4943; // "KKMIC"
static const uint16_t kEscapeKeyCode = 0x35;
static const NSUInteger kMaxIPCLineBytes = 1024 * 1024;
static NSObject *gOutputLock;

static NSString *JSONString(NSDictionary *dict, NSString *key) {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    id val = dict[key];
    return [val isKindOfClass:[NSString class]] ? (NSString *)val : nil;
}

static BOOL JSONBool(NSDictionary *dict, NSString *key, BOOL defaultValue) {
    if (![dict isKindOfClass:[NSDictionary class]]) return defaultValue;
    id val = dict[key];
    return [val isKindOfClass:[NSNumber class]] ? [(NSNumber *)val boolValue] : defaultValue;
}

static NSArray<NSString *> *JSONStringArray(NSDictionary *dict, NSString *key) {
    if (![dict isKindOfClass:[NSDictionary class]]) return @[];
    id val = dict[key];
    if (![val isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (id item in (NSArray *)val) {
        if ([item isKindOfClass:[NSString class]]) {
            [result addObject:(NSString *)item];
        }
    }
    return [result copy];
}

static NSString *NormalizedUUIDString(id raw) {
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSString *trimmed = [(NSString *)raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return nil;
    NSUUID *parsed = [[NSUUID alloc] initWithUUIDString:trimmed];
    return parsed ? parsed.UUIDString.uppercaseString : nil;
}

static NSString *PeripheralUUIDForHIDDevice(IOHIDDeviceRef device) {
    if (!device) return nil;
    id rawUniqueID = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDPhysicalDeviceUniqueIDKey));
    return NormalizedUUIDString(rawUniqueID);
}

@interface KKRemotePeripheralContext : NSObject
@property(nonatomic, copy) NSString *uuidKey;
@property(nonatomic, strong) CBPeripheral *peripheral;
@property(nonatomic, strong) CBCharacteristic *commandCharacteristic;
@property(nonatomic, strong) CBCharacteristic *audioCharacteristic;
@property(nonatomic, strong) CBCharacteristic *controlCharacteristic;
@property(nonatomic, strong) CBCharacteristic *batteryCharacteristic;
@property(nonatomic, strong) NSNumber *batteryLevel;
@property(nonatomic, assign) BOOL matchedViaATVV;
@property(nonatomic, assign) BOOL connectAttemptPending;
@property(nonatomic, assign) NSUInteger connectAttemptGeneration;
@property(nonatomic, assign) BOOL audioNotificationReady;
@property(nonatomic, assign) BOOL controlNotificationReady;
@property(nonatomic, assign) BOOL capabilityRequestOutstanding;
@property(nonatomic, assign) NSUInteger capabilityHandshakeGeneration;
@property(nonatomic, copy) NSString *disManufacturerName;
@property(nonatomic, copy) NSString *disModelNumber;
@property(nonatomic, copy) NSString *disFirmwareRevision;
@property(nonatomic, copy) NSString *disHardwareRevision;
@property(nonatomic, assign) uint16_t disVendorID;
@property(nonatomic, assign) uint16_t disProductID;
@property(nonatomic, assign) uint16_t disHIDVersion;
@property(nonatomic, assign) BOOL hasDISPnPID;
@property(nonatomic, strong) NSMutableSet<NSValue *> *hidDeviceKeys;
@property(nonatomic, assign) BOOL hadHIDDevice;
@property(nonatomic, assign) uint16_t hidVendorID;
@property(nonatomic, assign) uint16_t hidProductID;
@property(nonatomic, assign) uint16_t hidVersionNumber;
@property(nonatomic, assign) BOOL hasHIDVersionNumber;
@property(nonatomic, copy) NSString *hidProductName;
@property(nonatomic, copy) NSString *hidManufacturerName;
@property(nonatomic, assign) BOOL hidDeclaresPrivilegedInput;
@property(nonatomic, copy) NSString *lastUsage;
@property(nonatomic, assign) KKGoogleRemoteVariant remoteVariant;
@property(nonatomic, assign) KKGoogleModelFamily remoteModelFamily;
@property(nonatomic, assign) KKGoogleDetailedVariant remoteDetailedVariant;
@property(nonatomic, assign) BOOL requiresBtleLogRecovery;
@property(nonatomic, assign) BOOL remoteUsesDelayedHostOpenATVV;
@property(nonatomic, assign) BOOL hasSilent60sCutoffQuirk;
@property(nonatomic, assign) NSInteger capsVersion;
@property(nonatomic, assign) NSInteger codec;
@property(nonatomic, assign) NSInteger frameSize;
@property(nonatomic, assign) uint8_t streamID;
@property(nonatomic, assign) uint16_t sequence;
@property(nonatomic, assign) NSInteger predictor;
@property(nonatomic, assign) NSInteger stepIndex;
@property(nonatomic, strong) NSNumber *previous8kSample;
@property(nonatomic, assign) BOOL hasPendingSyncBeforeStart;
@property(nonatomic, assign) BOOL isStreaming;
@property(nonatomic, assign) BOOL delayedHostOpenAwaitingAudio;
@property(nonatomic, assign) BOOL delayedHostOpenPendingCheck;
@property(nonatomic, assign) BOOL voiceButtonPressed;
@property(nonatomic, assign) BOOL remappedATVVVoiceDown;
@property(nonatomic, assign) NSTimeInterval lastVoicePressUptime;
@property(nonatomic, assign) NSTimeInterval lastAudioStopUptime;
@property(nonatomic, assign) NSTimeInterval lastAudioFrameUptime;
@property(nonatomic, assign) NSUInteger audioFrameCount;
@property(nonatomic, assign) NSUInteger emittedAudioFrameCount;
- (instancetype)initWithUUIDKey:(NSString *)uuidKey;
- (void)resetBLEAndATVVState;
- (BOOL)isATVVReady;
@end

@implementation KKRemotePeripheralContext
- (instancetype)initWithUUIDKey:(NSString *)uuidKey {
    self = [super init];
    if (!self) return nil;
    _uuidKey = [uuidKey copy];
    _hidDeviceKeys = [NSMutableSet set];
    return self;
}

- (void)resetBLEAndATVVState {
    self.capabilityHandshakeGeneration++;
    self.connectAttemptGeneration++;
    self.connectAttemptPending = NO;
    self.capabilityRequestOutstanding = NO;
    self.audioNotificationReady = NO;
    self.controlNotificationReady = NO;
    self.commandCharacteristic = nil;
    self.audioCharacteristic = nil;
    self.controlCharacteristic = nil;
    self.batteryCharacteristic = nil;
    self.batteryLevel = nil;
    self.disManufacturerName = nil;
    self.disModelNumber = nil;
    self.disFirmwareRevision = nil;
    self.disHardwareRevision = nil;
    self.disVendorID = 0;
    self.disProductID = 0;
    self.disHIDVersion = 0;
    self.hasDISPnPID = NO;
    self.capsVersion = 0;
    self.codec = 0;
    self.frameSize = 0;
    self.streamID = 0;
    self.sequence = 0;
    self.predictor = 0;
    self.stepIndex = 0;
    self.isStreaming = NO;
    self.voiceButtonPressed = NO;
    self.remappedATVVVoiceDown = NO;
    self.audioFrameCount = 0;
    self.emittedAudioFrameCount = 0;
    self.lastAudioStopUptime = 0;
    self.lastAudioFrameUptime = 0;
    self.lastVoicePressUptime = 0;
    self.hasPendingSyncBeforeStart = NO;
    self.previous8kSample = nil;
    self.matchedViaATVV = NO;
    self.delayedHostOpenAwaitingAudio = NO;
    self.delayedHostOpenPendingCheck = NO;
}

- (BOOL)isATVVReady {
    return self.commandCharacteristic != nil && self.peripheral != nil && self.capsVersion != 0 && self.codec != 0;
}
@end

@class RemoteHelper;
#ifdef KKMIC_HELPER_TESTING
static __weak RemoteHelper *gTestingHelper;
#endif

@interface RemoteHelper : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property(nonatomic, strong) CBCentralManager *central;
@property(nonatomic, strong) CBPeripheral *peripheral;
@property(nonatomic, strong) CBCharacteristic *commandCharacteristic;
@property(nonatomic, strong) CBCharacteristic *audioCharacteristic;
@property(nonatomic, strong) CBCharacteristic *controlCharacteristic;
@property(nonatomic, strong) CBCharacteristic *batteryCharacteristic;
@property(nonatomic, strong) NSTimer *keepAliveTimer;
@property(nonatomic, strong) NSTimer *reopenTimer;
@property(nonatomic, strong) NSTimer *micOpenWatchdogTimer;
@property(nonatomic, strong) NSTimer *audioStallWatchdogTimer;
@property(nonatomic, assign) NSUInteger micOpenRetryCount;
@property(nonatomic, assign) NSUInteger emittedAudioFrameCount;
@property(nonatomic, assign) NSTimeInterval lastAudioStopUptime;
@property(nonatomic, assign) NSTimeInterval lastAudioFrameUptime;
@property(nonatomic, assign) NSTimeInterval lastVoicePressUptime;
@property(nonatomic, assign) NSTimeInterval reopenDelaySeconds;
@property(nonatomic, assign) NSTimeInterval micOpenWatchdogIntervalSeconds;
@property(nonatomic, assign) NSTimeInterval delayedHostOpenWatchdogIntervalSeconds;
@property(nonatomic, assign) NSTimeInterval coldMicOpenWatchdogIntervalSeconds;
@property(nonatomic, assign) NSTimeInterval audioStallWatchdogIntervalSeconds;
// Proactive segment rollover for remotes that go silent ~60 s after MIC_OPEN.
@property(nonatomic, assign) NSTimeInterval rolloverEarliestSeconds;
@property(nonatomic, assign) NSTimeInterval rolloverLatestSeconds;
@property(nonatomic, assign) NSTimeInterval rolloverStopAckTimeoutSeconds;
@property(nonatomic, assign) NSTimeInterval midCaptureReopenWatchdogIntervalSeconds;
@property(nonatomic, strong) NSTimer *rolloverStopAckTimer;
@property(nonatomic, assign) BOOL rolloverClosing;
@property(nonatomic, assign) BOOL midCaptureReopen;
@property(nonatomic, assign) NSTimeInterval segmentStartUptime;
@property(nonatomic, assign) double segmentLoudness;
@property(nonatomic, assign) NSUInteger segmentQuietFrames;
@property(nonatomic, assign) BOOL remoteUsesDelayedHostOpenATVV;
@property(nonatomic, assign) BOOL hasSilent60sCutoffQuirk;
@property(nonatomic, assign) BOOL delayedHostOpenAwaitingAudio;
@property(nonatomic, assign) BOOL delayedHostOpenPendingCheck;
@property(nonatomic, assign) KKGoogleRemoteVariant remoteVariant;
@property(nonatomic, assign) KKGoogleModelFamily remoteModelFamily;
@property(nonatomic, assign) KKGoogleDetailedVariant remoteDetailedVariant;
@property(nonatomic, assign) BOOL requiresBtleLogRecovery;
@property(nonatomic, strong) NSMutableSet<NSValue *> *matchedHIDDevices;
@property(nonatomic, strong) NSMutableSet<NSValue *> *seizedHIDDevices;
@property(nonatomic, strong) NSMutableDictionary<NSValue *, NSDictionary *> *matchedHIDMetadataByDevice;
@property(nonatomic, assign) uint16_t hidVendorID;
@property(nonatomic, assign) uint16_t hidProductID;
@property(nonatomic, assign) uint16_t hidVersionNumber;
@property(nonatomic, assign) BOOL hasHIDVersionNumber;
@property(nonatomic, copy) NSString *hidProductName;
@property(nonatomic, copy) NSString *hidManufacturerName;
@property(nonatomic, assign) BOOL hidDeclaresPrivilegedInput;
@property(nonatomic, copy) NSString *disManufacturerName;
@property(nonatomic, copy) NSString *disModelNumber;
@property(nonatomic, copy) NSString *disFirmwareRevision;
@property(nonatomic, copy) NSString *disHardwareRevision;
@property(nonatomic, assign) uint16_t disVendorID;
@property(nonatomic, assign) uint16_t disProductID;
@property(nonatomic, assign) uint16_t disHIDVersion;
@property(nonatomic, assign) BOOL hasDISPnPID;
@property(nonatomic, strong) NSTimer *discoveryTimer;
@property(nonatomic, strong) NSTimer *discoveryWindowTimer;
@property(nonatomic, assign) BOOL scanningEmitted;
@property(nonatomic, assign) BOOL hidDevicePresent;
@property(nonatomic, strong) NSDictionary *keyboardConfig;
@property(nonatomic, assign) IOHIDManagerRef hidManager;
@property(nonatomic, assign) CFMachPortRef eventTap;
@property(nonatomic, assign) CFRunLoopSourceRef eventTapSource;
@property(nonatomic, assign) NSInteger capsVersion;
@property(nonatomic, assign) NSInteger codec;
@property(nonatomic, assign) NSInteger frameSize;
@property(nonatomic, assign) uint8_t streamID;
@property(nonatomic, assign) uint16_t sequence;
@property(nonatomic, assign) NSInteger predictor;
@property(nonatomic, assign) NSInteger stepIndex;
@property(nonatomic, assign) BOOL isStreaming;
@property(nonatomic, assign) BOOL keepCaptureOpen;
@property(nonatomic, assign) ATVVCaptureGate captureGate;
@property(nonatomic, assign) BOOL voiceButtonPressed;
@property(nonatomic, assign) BOOL voiceKeyCaptureEnabled;
@property(nonatomic, assign) BOOL standardVoiceKeyCaptureEnabled;
@property(nonatomic, assign) BOOL jieli011bVoiceKeyCaptureEnabled;
@property(nonatomic, assign) BOOL hasPerProfileVoiceKeyGate;
@property(nonatomic, assign) BOOL remappedATVVVoiceDown;
@property(nonatomic, strong) NSMutableDictionary<NSString *, KKRemotePeripheralContext *> *remoteContextsByUUID;
@property(nonatomic, copy) NSString *activePeripheralUUID;
@property(nonatomic, copy) NSString *capturingPeripheralUUID;
@property(nonatomic, copy) NSString *probePeripheralUUID;
@property(nonatomic, assign) NSTimeInterval captureProbeTimeoutSeconds;
@property(nonatomic, strong) dispatch_queue_t axFocusQueue;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *heldPassthroughKeyCodes;
@property(nonatomic, assign) NSUInteger audioFrameCount;
@property(nonatomic, assign) BOOL escapeCancelActive;
@property(nonatomic, assign) BOOL escapeCancelDown;
@property(nonatomic, assign) uint16_t activeHeldModifierKeyCode;
@property(nonatomic, assign) BOOL appSwitcherActive;
@property(nonatomic, assign) BOOL appSwitcherCommandDown;
@property(nonatomic, assign) BOOL appSwitcherEscapeDown;
@property(nonatomic, assign) BOOL physicalEscapeDown;
@property(nonatomic, assign) NSUInteger appSwitcherGeneration;
@property(nonatomic, assign) NSTimeInterval appSwitcherEscapeReleaseDelaySeconds;
@property(nonatomic, assign) BOOL keyboardTriggerDown;
@property(nonatomic, assign) BOOL modifierTriggerPending;
@property(nonatomic, assign) BOOL modifierChording;
@property(nonatomic, assign) NSUInteger modifierTriggerGeneration;
@property(nonatomic, assign) NSTimeInterval lastScrollOrGestureTime;
@property(nonatomic, assign) KKModifierState keyboardModifierState;
@property(nonatomic, assign) BOOL filePickerOpen;
@property(nonatomic, assign) BOOL hasPendingSyncBeforeStart;
@property(nonatomic, assign) BOOL stopped;
@property(nonatomic, copy) NSString *snapnotePendingActionId;
@property(nonatomic, assign) BOOL snapnoteShortcutSent;
@property(nonatomic, strong) NSString *lastUsage;
@property(nonatomic, assign) BOOL audioNotificationReady;
@property(nonatomic, assign) BOOL controlNotificationReady;
@property(nonatomic, assign) BOOL capabilityRequestOutstanding;
@property(nonatomic, assign) BOOL pendingMicrophoneOpen;
@property(nonatomic, assign) BOOL connectAttemptPending;
@property(nonatomic, assign) BOOL peripheralMatchedViaATVV;
@property(nonatomic, strong) NSNumber *previous8kSample;

- (void)handleReportID:(uint32_t)reportID data:(NSData *)data;
- (void)handleReportID:(uint32_t)reportID data:(NSData *)data device:(IOHIDDeviceRef)device;
- (void)handleHIDUsagePage:(uint32_t)usagePage usage:(uint32_t)usage value:(CFIndex)value;
- (void)handleHIDUsagePage:(uint32_t)usagePage usage:(uint32_t)usage value:(CFIndex)value device:(IOHIDDeviceRef)device;
- (void)emitButtonDownAndTriggerDiscoveryForCanonicalCode:(uint8_t)canonicalCode peripheralUUID:(NSString *)peripheralUUID;
- (KKRemotePeripheralContext *)ensureContextForUUID:(NSString *)rawUUID;
- (KKRemotePeripheralContext *)contextForPeripheral:(CBPeripheral *)peripheral;
- (KKRemotePeripheralContext *)activeContext;
- (void)activateContext:(KKRemotePeripheralContext *)ctx;
- (void)saveLegacyATVVStateToContext:(KKRemotePeripheralContext *)ctx;
- (BOOL)hasAnyConnectedPeripheral;
- (BOOL)hasUnconnectedMatchedHIDRemote;
- (BOOL)isContextJieLi011B:(KKRemotePeripheralContext *)ctx;
- (BOOL)voiceKeyEnabledForContext:(KKRemotePeripheralContext *)ctx;
- (KKGoogleRemoteProfile)recomputeProfileForContext:(KKRemotePeripheralContext *)ctx;
- (NSDictionary *)metadataPayloadForContext:(KKRemotePeripheralContext *)ctx includeATVV:(BOOL)includeATVV;
- (void)requestCapabilitiesIfReadyForContext:(KKRemotePeripheralContext *)ctx;
- (void)failContext:(KKRemotePeripheralContext *)ctx message:(NSString *)message;
- (void)closeMicrophoneForcefullyOnContext:(KKRemotePeripheralContext *)ctx;
- (void)writeCommand:(NSData *)data toContext:(KKRemotePeripheralContext *)ctx;
- (void)parseCapabilities:(NSData *)data forContext:(KKRemotePeripheralContext *)ctx;
- (void)handleControl:(NSData *)data forContext:(KKRemotePeripheralContext *)ctx;
- (void)decodeAudio:(NSData *)data forContext:(KKRemotePeripheralContext *)ctx;
- (NSArray<CBPeripheral *> *)retrieveKnownChromecastPeripherals;
- (BOOL)handleKeyboardType:(CGEventType)type event:(CGEventRef)event;
- (void)handleCommand:(NSDictionary *)message;
- (void)postTarget:(NSString *)target;
- (BOOL)postUnicodeChunks:(NSString *)text;
- (void)postUnicodeText:(NSString *)text completion:(void (^)(BOOL ok))completion;
- (void)postStringOnly:(NSString *)text;
- (void)postStringAndEnter:(NSString *)text;
- (BOOL)focusInputElementInApplication:(pid_t)pid;
- (void)focusInputElementInApplication:(pid_t)pid completion:(void (^)(BOOL focused))completion;
- (void)focusApplicationInputWhenFrontmost:(NSString *)bundleId attempt:(NSUInteger)attempt;
- (void)attemptAXFocusForApplicationWithBundleId:(NSString *)bundleId pid:(pid_t)pid axAttempt:(NSUInteger)axAttempt;
- (void)finishOpenAppFocusFallbackForBundleId:(NSString *)bundleId;
- (void)releaseAllHeldPassthroughKeys;
- (BOOL)triggerNotificationCenterViaAccessibility;
- (void)triggerContextMenuAction;
- (void)postKeyCode:(uint16_t)keyCode modifiers:(NSArray<NSString *> *)modifiers;
- (void)postKeyCodeWithoutText:(uint16_t)keyCode keyDown:(BOOL)down flags:(CGEventFlags)flags;
- (void)postOptionLShortcutWithoutText;
- (void)prepareSnapNoteAndTriggerGlobalNewNote:(NSString *)actionId shortcut:(NSString *)shortcut;
- (void)sendSnapNoteGlobalNewNoteShortcutWithActionId:(NSString *)actionId shortcut:(NSString *)shortcut attempt:(NSUInteger)attempt;
- (void)postSnapNoteGlobalNewNoteShortcut:(NSString *)shortcut;
- (void)completeSnapNoteNewNoteActionWithActionId:(NSString *)actionId;
- (void)prepareAppleNotesAndCreateNewNoteWithActionId:(NSString *)actionId tag:(NSString *)tag;
- (void)waitForAppleNotesFrontmostAndSendNewNoteWithActionId:(NSString *)effectiveActionId
                                            originalActionId:(NSString *)originalActionId
                                                         tag:(NSString *)tag
                                                     attempt:(NSUInteger)attempt;
- (void)completeAppleNotesNewNoteWithActionId:(NSString *)effectiveActionId
                             originalActionId:(NSString *)originalActionId
                                          tag:(NSString *)tag;
- (void)postKeyCode:(uint16_t)keyCode keyDown:(BOOL)down flags:(CGEventFlags)flags;
- (BOOL)resolvePrintableASCIICharacter:(UniChar)character
                                layout:(const UCKeyboardLayout *)layout
                               keyCode:(uint16_t *)keyCode
                                 flags:(CGEventFlags *)flags;
- (NSArray<NSDictionary *> *)physicalKeyStrokesForASCIIText:(NSString *)text;
- (void)postPhysicalKeyStroke:(NSDictionary *)stroke;
- (void)beginAppSwitcher;
- (void)beginAppSwitcherWithDirection:(NSInteger)direction;
- (void)finishAppSwitcher:(BOOL)commit;
- (void)restartAppSwitcherTimeout;
- (BOOL)isEscapeKeyPhysicallyHeld;
- (BOOL)isEscapeKeyStuckInSystem;
- (void)clearStuckSyntheticEscapeIfNeeded;
- (void)scheduleAppSwitcherEscapeReleaseForGeneration:(NSUInteger)generation attempt:(NSUInteger)attempt;
- (void)chooseFileForButton:(NSString *)buttonId pickerId:(NSString *)pickerId;
- (NSArray<NSDictionary *> *)installedApplications;
- (void)resetATVVState;
- (void)cancelMicrophoneOpenTimers;
- (void)armAudioStallWatchdogIfNeeded;
- (void)cancelAudioStallWatchdog;
- (void)scheduleReopenAfterDelay:(NSTimeInterval)delay;
- (void)scheduleDelayedHostOpenCheckAfterDelay:(NSTimeInterval)delay;
- (void)armMicOpenWatchdog;
- (void)failActiveCaptureWithCode:(NSUInteger)code message:(NSString *)message;
- (BOOL)isATVVReady;
- (BOOL)isBluetoothPoweredOn;
- (BOOL)armCaptureProbe:(NSString *)origin;
- (void)requestCapabilitiesIfReady;
- (void)failCurrentPeripheral:(NSString *)message;
- (void)discoverRemote;
- (void)startDiscoveryWindowWithDuration:(NSTimeInterval)duration;
- (void)pollOrScanForRemote;
- (void)startDiscoveryTimer;
- (void)stopDiscoveryTimer;
- (BOOL)refreshHIDDevicePresence;
- (BOOL)configureMatchedHIDDevice:(IOHIDDeviceRef)device metadataOut:(NSDictionary **)metadataOut;
- (void)handleRemovedHIDDevice:(IOHIDDeviceRef)device;
- (void)releasePeripheralForSystemPairingIfNeeded;
- (KKGoogleRemoteProfile)recomputeResolvedRemoteProfile;
- (NSDictionary *)currentDeviceMetadataPayloadIncludingATVV:(BOOL)includeATVV;
- (NSDictionary *)hidConnectedPayloadForVendorId:(uint16_t)vendorId
                                       productId:(uint16_t)productId
                                   versionNumber:(uint16_t)versionNumber
                                         product:(NSString *)product
                                    manufacturer:(NSString *)manufacturer
                                      privileged:(BOOL)privileged
                                      profileOut:(KKGoogleRemoteProfile *)profileOut;
- (NSUserDefaults *)preferencesStore;
- (BOOL)isExcludedRemoteName:(NSString *)name;
- (BOOL)matchesKnownRemoteName:(NSString *)name;
- (BOOL)isChromecastRemote:(CBPeripheral *)peripheral;
- (BOOL)advertisementDataContainsATVVService:(NSDictionary<NSString *, id> *)advertisementData;
- (BOOL)isRememberedATVVPeripheral:(CBPeripheral *)peripheral;
- (CBPeripheral *)retrieveKnownChromecastPeripheral;
- (void)rememberChromecastPeripheral:(CBPeripheral *)peripheral atvvVerified:(BOOL)atvvVerified;
- (void)forgetChromecastPeripheral:(CBPeripheral *)peripheral;
- (void)connectPeripheral:(CBPeripheral *)peripheral;
- (void)connectPeripheral:(CBPeripheral *)peripheral matchedViaATVV:(BOOL)matchedViaATVV;
- (void)retryScan;
- (void)teardownKeyboardTap;
- (void)restartKeyboardTap;
- (void)startTapOrderGuard;
- (void)stopTapOrderGuard;
#ifdef KKMIC_HELPER_TESTING
@property(nonatomic, assign) BOOL testATVVReady;
@property(nonatomic, assign) BOOL testBluetoothPoweredOn;
@property(nonatomic, assign) BOOL testEscapePhysicallyHeld;
@property(nonatomic, assign) BOOL testEscapeStuckInSystem;
@property(nonatomic, assign) NSUInteger testDiscoveryWindowStartCount;
@property(nonatomic, assign) NSTimeInterval testLastDiscoveryWindowDuration;
@property(nonatomic, strong) NSUserDefaults *testUserDefaults;
@property(nonatomic, copy) void (^onEmit)(NSString *type, NSDictionary *payload);
@property(nonatomic, copy) void (^onWriteCommand)(NSData *data);
@property(nonatomic, copy) void (^onPostKeyCode)(uint16_t keyCode, BOOL down, CGEventFlags flags);
- (instancetype)initForTesting;
- (void)handleControl:(NSData *)data;
- (void)decodeAudio:(NSData *)data;
- (void)openMicrophone;
- (void)closeMicrophoneForcefully;
- (void)shutdown;
#endif
@end

static void Emit(NSString *type, NSDictionary *fields) {
    if (!gOutputLock) gOutputLock = [NSObject new];
    NSMutableDictionary *object = fields ? [fields mutableCopy] : [NSMutableDictionary new];
    object[@"type"] = type;
#ifdef KKMIC_HELPER_TESTING
    RemoteHelper *testingHelper = gTestingHelper;
    if (testingHelper) {
        if (testingHelper.onEmit) {
            testingHelper.onEmit(type, [object copy]);
        }
        return;
    }
#endif
    NSError *error = nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingSortedKeys error:&error];
    if (!json) return;
    NSMutableData *line = [json mutableCopy];
    const uint8_t newline = '\n';
    [line appendBytes:&newline length:1];
    @synchronized (gOutputLock) {
        NSError *writeError = nil;
        [[NSFileHandle fileHandleWithStandardOutput] writeData:line error:&writeError];
        (void)writeError;
    }
}

static void Log(NSString *message) {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper) return;
#endif
    NSData *data = [[message stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return;
    NSError *writeError = nil;
    [[NSFileHandle fileHandleWithStandardError] writeData:data error:&writeError];
    (void)writeError;
}

static void HIDInputReportCallback(
    void *context, IOReturn result, void *sender, IOHIDReportType type,
    uint32_t reportID, uint8_t *report, CFIndex reportLength
) {
    if (!context || result != kIOReturnSuccess || reportLength <= 0) return;
    RemoteHelper *helper = (__bridge RemoteHelper *)context;
    [helper handleReportID:reportID
                      data:[NSData dataWithBytes:report length:(NSUInteger)reportLength]
                    device:(IOHIDDeviceRef)sender];
}

static void HIDInputValueCallback(
    void *context, IOReturn result, void *sender, IOHIDValueRef value
) {
    if (!context || result != kIOReturnSuccess || !value) return;
    IOHIDElementRef element = IOHIDValueGetElement(value);
    if (!element) return;
    uint32_t usagePage = IOHIDElementGetUsagePage(element);
    uint32_t usage = IOHIDElementGetUsage(element);
    CFIndex intValue = IOHIDValueGetIntegerValue(value);
    RemoteHelper *helper = (__bridge RemoteHelper *)context;
    [helper handleHIDUsagePage:usagePage usage:usage value:intValue device:(IOHIDDeviceRef)sender];
}

static BOOL HIDUsagePairsDeclarePrivilegedInput(
    NSNumber *primaryUsagePage,
    NSNumber *primaryUsage,
    NSArray *usagePairs
) {
    if (primaryUsagePage && primaryUsage) {
        NSInteger page = primaryUsagePage.integerValue;
        NSInteger usage = primaryUsage.integerValue;
        if (page == kHIDPage_GenericDesktop &&
            (usage == kHIDUsage_GD_Keyboard || usage == kHIDUsage_GD_Mouse)) {
            return YES;
        }
    }
    if ([usagePairs isKindOfClass:[NSArray class]]) {
        for (id entry in usagePairs) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *pair = (NSDictionary *)entry;
            NSNumber *pageNum = pair[@(kIOHIDDeviceUsagePageKey)];
            NSNumber *usageNum = pair[@(kIOHIDDeviceUsageKey)];
            if (pageNum && usageNum &&
                pageNum.integerValue == kHIDPage_GenericDesktop &&
                (usageNum.integerValue == kHIDUsage_GD_Keyboard ||
                 usageNum.integerValue == kHIDUsage_GD_Mouse)) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL HIDUsagePairsDeclareConsumerOrKeyboard(
    NSNumber *primaryUsagePage,
    NSNumber *primaryUsage,
    NSArray *usagePairs
) {
    if (primaryUsagePage && primaryUsage) {
        NSInteger page = primaryUsagePage.integerValue;
        NSInteger usage = primaryUsage.integerValue;
        if ((page == kHIDPage_Consumer && usage == kHIDUsage_Csmr_ConsumerControl) ||
            (page == kHIDPage_GenericDesktop && usage == kHIDUsage_GD_Keyboard)) {
            return YES;
        }
    }
    if ([usagePairs isKindOfClass:[NSArray class]]) {
        for (id entry in usagePairs) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *pair = (NSDictionary *)entry;
            NSNumber *pageNum = pair[@(kIOHIDDeviceUsagePageKey)];
            NSNumber *usageNum = pair[@(kIOHIDDeviceUsageKey)];
            if (!pageNum || !usageNum) continue;
            NSInteger page = pageNum.integerValue;
            NSInteger usage = usageNum.integerValue;
            if ((page == kHIDPage_Consumer && usage == kHIDUsage_Csmr_ConsumerControl) ||
                (page == kHIDPage_GenericDesktop && usage == kHIDUsage_GD_Keyboard)) {
                return YES;
            }
        }
    }
    return NO;
}

static NSString *TrimmedUTF8StringFromDISData(NSData *data) {
    if (!data || data.length == 0) return nil;
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;
    while (len > 0 && bytes[len - 1] == 0x00) {
        len--;
    }
    if (len == 0) return nil;
    NSString *raw = [[NSString alloc] initWithBytes:bytes length:len encoding:NSUTF8StringEncoding];
    if (!raw) return nil;
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length > 0 ? trimmed : nil;
}

static void HIDDeviceMatchedCallback(void *context, IOReturn result, void *sender, IOHIDDeviceRef device) {
    if (result != kIOReturnSuccess || !context || !device) return;
    RemoteHelper *helper = (__bridge RemoteHelper *)context;
    NSDictionary *hidPayload = nil;
    if (![helper configureMatchedHIDDevice:device metadataOut:&hidPayload]) {
        return;
    }
    if (hidPayload) {
        Emit(@"hid_connected", hidPayload);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        helper.hidDevicePresent = YES;
        if (helper.stopped || helper.central.state != CBManagerStatePoweredOn) return;
        [helper pollOrScanForRemote];
        if ([helper hasUnconnectedMatchedHIDRemote] || ![helper hasAnyConnectedPeripheral]) {
            [helper startDiscoveryWindowWithDuration:15.0];
        }
    });
}

static void HIDDeviceRemovedCallback(void *context, IOReturn result, void *sender, IOHIDDeviceRef device) {
    if (!context) return;
    RemoteHelper *helper = (__bridge RemoteHelper *)context;
    [helper handleRemovedHIDDevice:device];
}

static CGEventRef KeyboardEventCallback(
    CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *refcon
) {
    if (!refcon) return event;
    RemoteHelper *helper = (__bridge RemoteHelper *)refcon;
    return [helper handleKeyboardType:type event:event] ? NULL : event;
}

@implementation RemoteHelper

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _keyboardConfig = @{@"enabled": @NO, @"key": @"Fn", @"modifiers": @[], @"captureCancelOnly": @NO};
    _matchedHIDDevices = [NSMutableSet set];
    _seizedHIDDevices = [NSMutableSet set];
    _matchedHIDMetadataByDevice = [NSMutableDictionary dictionary];
    _reopenDelaySeconds = 0.060;
    _micOpenWatchdogIntervalSeconds = 0.350;
    _delayedHostOpenWatchdogIntervalSeconds = 2.200;
    _coldMicOpenWatchdogIntervalSeconds = 0.650;
    _audioStallWatchdogIntervalSeconds = 2.000;
    _rolloverEarliestSeconds = 45.0;
    _rolloverLatestSeconds = 55.0;
    _rolloverStopAckTimeoutSeconds = 0.600;
    _midCaptureReopenWatchdogIntervalSeconds = 1.800;
    _captureProbeTimeoutSeconds = 2.000;
    _appSwitcherEscapeReleaseDelaySeconds = 0.040;
    _activeHeldModifierKeyCode = UINT16_MAX;
    _voiceKeyCaptureEnabled = YES;
    _standardVoiceKeyCaptureEnabled = YES;
    _jieli011bVoiceKeyCaptureEnabled = YES;
    _hasPerProfileVoiceKeyGate = NO;
    _remappedATVVVoiceDown = NO;
    _remoteContextsByUUID = [NSMutableDictionary dictionary];
    _heldPassthroughKeyCodes = [NSMutableSet set];
    _axFocusQueue = dispatch_queue_create("local.kkvoice.remote-helper.ax-focus", DISPATCH_QUEUE_SERIAL);
    _central = [[CBCentralManager alloc] initWithDelegate:self queue:dispatch_get_main_queue()];
    [self startInputReader];
    Emit(@"helper_started", @{@"vendorId": @(kRemoteVendorID), @"productId": @(kRemoteProductID)});
    return self;
}

#ifdef KKMIC_HELPER_TESTING
- (instancetype)initForTesting {
    self = [super init];
    if (!self) return nil;
    _keyboardConfig = @{@"enabled": @NO, @"key": @"Fn", @"modifiers": @[], @"captureCancelOnly": @NO};
    _matchedHIDDevices = [NSMutableSet set];
    _seizedHIDDevices = [NSMutableSet set];
    _matchedHIDMetadataByDevice = [NSMutableDictionary dictionary];
    _reopenDelaySeconds = 0.060;
    _micOpenWatchdogIntervalSeconds = 0.350;
    _delayedHostOpenWatchdogIntervalSeconds = 2.200;
    _coldMicOpenWatchdogIntervalSeconds = 0.650;
    _audioStallWatchdogIntervalSeconds = 2.000;
    _rolloverEarliestSeconds = 45.0;
    _rolloverLatestSeconds = 55.0;
    _rolloverStopAckTimeoutSeconds = 0.600;
    _midCaptureReopenWatchdogIntervalSeconds = 1.800;
    _captureProbeTimeoutSeconds = 2.000;
    _appSwitcherEscapeReleaseDelaySeconds = 0.040;
    _activeHeldModifierKeyCode = UINT16_MAX;
    _voiceKeyCaptureEnabled = YES;
    _standardVoiceKeyCaptureEnabled = YES;
    _jieli011bVoiceKeyCaptureEnabled = YES;
    _hasPerProfileVoiceKeyGate = NO;
    _remappedATVVVoiceDown = NO;
    _remoteContextsByUUID = [NSMutableDictionary dictionary];
    _heldPassthroughKeyCodes = [NSMutableSet set];
    _axFocusQueue = dispatch_queue_create("local.kkvoice.remote-helper.ax-focus", DISPATCH_QUEUE_SERIAL);
    _capsVersion = 0x0100;
    _codec = 0x02;
    _frameSize = 134;
    gTestingHelper = self;
    return self;
}

- (void)setTestATVVReady:(BOOL)testATVVReady {
    _testATVVReady = testATVVReady;
    if (testATVVReady) {
        if (self.capsVersion == 0) self.capsVersion = 0x0100;
        if (self.codec == 0) self.codec = 0x02;
        if (self.frameSize == 0) self.frameSize = 134;
    }
}
#endif

- (BOOL)isATVVReady {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self) {
        return self.testATVVReady && self.capsVersion != 0 && self.codec != 0;
    }
#endif
    return self.commandCharacteristic != nil && self.peripheral != nil && self.capsVersion != 0 && self.codec != 0;
}

- (BOOL)isBluetoothPoweredOn {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self) {
        return self.testBluetoothPoweredOn;
    }
#endif
    return self.central.state == CBManagerStatePoweredOn;
}

- (void)cancelAudioStallWatchdog {
    [self.audioStallWatchdogTimer invalidate];
    self.audioStallWatchdogTimer = nil;
}

- (void)armAudioStallWatchdogIfNeeded {
    if (self.stopped || !self.keepCaptureOpen || !self.isStreaming || ![self isATVVReady]) {
        [self cancelAudioStallWatchdog];
        return;
    }
    if (!self.remoteUsesDelayedHostOpenATVV && !self.hasSilent60sCutoffQuirk) {
        return;
    }
    if (self.audioStallWatchdogTimer) return;
    NSTimeInterval stallInterval = self.audioStallWatchdogIntervalSeconds > 0
        ? self.audioStallWatchdogIntervalSeconds : 2.000;
    NSTimeInterval pollInterval = MAX(0.015, MIN(0.500, stallInterval / 2.0));
    __weak RemoteHelper *weakSelf = self;
    self.audioStallWatchdogTimer = [NSTimer scheduledTimerWithTimeInterval:pollInterval repeats:YES block:^(NSTimer *timer) {
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped || !helper.keepCaptureOpen || !helper.isStreaming || ![helper isATVVReady]) {
            [timer invalidate];
            if (helper && helper.audioStallWatchdogTimer == timer) helper.audioStallWatchdogTimer = nil;
            return;
        }
        if (helper.emittedAudioFrameCount == 0 || helper.lastAudioFrameUptime <= 0) return;
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        NSTimeInterval currentStallInterval = helper.audioStallWatchdogIntervalSeconds > 0
            ? helper.audioStallWatchdogIntervalSeconds : 2.000;
        if ((now - helper.lastAudioFrameUptime) >= currentStallInterval) {
            NSUInteger frames = helper.emittedAudioFrameCount;
            [helper cancelAudioStallWatchdog];
            helper.audioFrameCount = 0;
            helper.emittedAudioFrameCount = 0;
            helper.micOpenRetryCount = 0;
            Emit(@"audio_stall_reopen_requested", @{@"frames": @(frames)});
            [helper closeMicrophoneForcefully];
            helper.midCaptureReopen = YES;
            [helper scheduleReopenAfterDelay:helper.reopenDelaySeconds];
            KKRemotePeripheralContext *activeCtx = [helper activeContext];
            if (activeCtx) [helper saveLegacyATVVStateToContext:activeCtx];
        }
    }];
}

- (void)trackSegmentSamples:(const int16_t *)samples count:(NSUInteger)count {
    if (!self.hasSilent60sCutoffQuirk || !self.keepCaptureOpen || !self.isStreaming || self.rolloverClosing) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    double sum = 0;
    for (NSUInteger i = 0; i < count; i++) sum += abs((int)samples[i]);
    double level = sum / (double)count;
    if (self.emittedAudioFrameCount == 1 || self.segmentStartUptime <= 0) {
        self.segmentStartUptime = now;
        self.segmentLoudness = level;
        self.segmentQuietFrames = 0;
    }
    self.segmentQuietFrames = level < self.segmentLoudness * 0.3 ? self.segmentQuietFrames + 1 : 0;
    self.segmentLoudness += (level - self.segmentLoudness) * 0.005;
    NSTimeInterval age = now - self.segmentStartUptime;
    // Prefer a pause (~250 ms at ~60 frames/s) so the ~1.4 s hole costs few words.
    if (age >= self.rolloverLatestSeconds ||
        (age >= self.rolloverEarliestSeconds && self.segmentQuietFrames >= 15)) {
        [self beginSegmentRolloverAtAge:age];
    }
}

- (void)beginSegmentRolloverAtAge:(NSTimeInterval)age {
    // Keep isStreaming=YES so the tail before AUDIO_STOP is still decoded. The
    // AUDIO_STOP handler reopens; reopening before that ack can be ignored.
    [self cancelAudioStallWatchdog];
    self.rolloverClosing = YES;
    self.midCaptureReopen = YES;
    self.segmentStartUptime = 0;
    Emit(@"audio_segment_rollover", @{@"frames": @(self.emittedAudioFrameCount), @"age": @(age)});
    uint8_t bytesV04[] = {0x0D};
    uint8_t bytesV10[] = {0x0D, self.streamID};
    [self writeCommand:self.capsVersion == 0x0004
        ? [NSData dataWithBytes:bytesV04 length:sizeof(bytesV04)]
        : [NSData dataWithBytes:bytesV10 length:sizeof(bytesV10)]];
    [self.rolloverStopAckTimer invalidate];
    __weak RemoteHelper *weakSelf = self;
    self.rolloverStopAckTimer = [NSTimer scheduledTimerWithTimeInterval:self.rolloverStopAckTimeoutSeconds repeats:NO block:^(NSTimer *timer) {
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.rolloverStopAckTimer != timer) return;
        helper.rolloverStopAckTimer = nil;
        if (helper.stopped || !helper.keepCaptureOpen || !helper.rolloverClosing) return;
        helper.rolloverClosing = NO;
        helper.isStreaming = NO;
        helper.audioFrameCount = 0;
        helper.emittedAudioFrameCount = 0;
        helper.micOpenRetryCount = 0;
        [helper openMicrophone];
        KKRemotePeripheralContext *activeCtx = [helper activeContext];
        if (activeCtx) [helper saveLegacyATVVStateToContext:activeCtx];
    }];
}

- (void)cancelMicrophoneOpenTimers {
    [self.rolloverStopAckTimer invalidate];
    self.rolloverStopAckTimer = nil;
    self.rolloverClosing = NO;
    self.midCaptureReopen = NO;
    self.segmentStartUptime = 0;
    [self.reopenTimer invalidate];
    self.reopenTimer = nil;
    [self.micOpenWatchdogTimer invalidate];
    self.micOpenWatchdogTimer = nil;
    [self cancelAudioStallWatchdog];
    self.micOpenRetryCount = 0;
}

- (void)scheduleReopenAfterDelay:(NSTimeInterval)delay {
    [self.reopenTimer invalidate];
    self.reopenTimer = nil;
    [self.micOpenWatchdogTimer invalidate];
    self.micOpenWatchdogTimer = nil;
    if (delay < 0) delay = 0;
    __weak RemoteHelper *weakSelf = self;
    self.reopenTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        RemoteHelper *helper = weakSelf;
        if (!helper) return;
        if (helper.reopenTimer == timer) helper.reopenTimer = nil;
        if (helper.stopped || !helper.keepCaptureOpen || helper.isStreaming) return;
        [helper openMicrophone];
        KKRemotePeripheralContext *activeCtx = [helper activeContext];
        if (activeCtx) [helper saveLegacyATVVStateToContext:activeCtx];
    }];
}

- (void)scheduleDelayedHostOpenCheckAfterDelay:(NSTimeInterval)delay {
    [self.reopenTimer invalidate];
    self.reopenTimer = nil;
    [self.micOpenWatchdogTimer invalidate];
    self.micOpenWatchdogTimer = nil;
    if (delay < 0) delay = 0;
    __weak RemoteHelper *weakSelf = self;
    self.reopenTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        RemoteHelper *helper = weakSelf;
        if (!helper) return;
        if (helper.reopenTimer == timer) helper.reopenTimer = nil;
        if (helper.stopped || !helper.keepCaptureOpen) return;
        helper.delayedHostOpenPendingCheck = NO;
        if (helper.audioFrameCount == 0) {
            helper.isStreaming = NO;
            [helper openMicrophone];
        } else if (helper.emittedAudioFrameCount == 0 && !helper.micOpenWatchdogTimer) {
            [helper armMicOpenWatchdog];
        }
        KKRemotePeripheralContext *activeCtx = [helper activeContext];
        if (activeCtx) [helper saveLegacyATVVStateToContext:activeCtx];
    }];
}

- (void)armMicOpenWatchdog {
    [self.micOpenWatchdogTimer invalidate];
    self.micOpenWatchdogTimer = nil;
    if (self.stopped || !self.keepCaptureOpen || ![self isATVVReady]) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    BOOL recentPhysicalVoicePress = self.lastVoicePressUptime > 0 &&
        (now - self.lastVoicePressUptime) >= 0.0 &&
        (now - self.lastVoicePressUptime) < 3.0;
    NSTimeInterval interval;
    NSUInteger maxRetries = 4;
    if (self.midCaptureReopen) {
        // Audio resumes ~1.40 s after MIC_CLOSE; the cold-open budget is too short.
        interval = self.midCaptureReopenWatchdogIntervalSeconds;
    } else if (self.remoteUsesDelayedHostOpenATVV) {
        if (recentPhysicalVoicePress) {
            interval = self.delayedHostOpenWatchdogIntervalSeconds > 0
                ? self.delayedHostOpenWatchdogIntervalSeconds : 2.200;
            maxRetries = 4;
        } else {
            interval = self.coldMicOpenWatchdogIntervalSeconds > 0
                ? self.coldMicOpenWatchdogIntervalSeconds : 0.650;
            maxRetries = 1;
        }
    } else {
        interval = self.micOpenWatchdogIntervalSeconds > 0
            ? self.micOpenWatchdogIntervalSeconds : 0.350;
        maxRetries = 4;
    }
    __weak RemoteHelper *weakSelf = self;
    self.micOpenWatchdogTimer = [NSTimer scheduledTimerWithTimeInterval:interval repeats:NO block:^(NSTimer *timer) {
        RemoteHelper *helper = weakSelf;
        if (!helper) return;
        if (helper.micOpenWatchdogTimer == timer) helper.micOpenWatchdogTimer = nil;
        if (helper.stopped || !helper.keepCaptureOpen || ![helper isATVVReady]) return;
        if (helper.emittedAudioFrameCount > 0) {
            helper.micOpenRetryCount = 0;
            return;
        }
        if (helper.micOpenRetryCount < maxRetries) {
            helper.micOpenRetryCount++;
            helper.isStreaming = NO;
            Emit(@"mic_open_retry", @{@"attempt": @(helper.micOpenRetryCount)});
            [helper openMicrophone];
            KKRemotePeripheralContext *activeCtx = [helper activeContext];
            if (activeCtx) [helper saveLegacyATVVStateToContext:activeCtx];
        } else {
            [helper failActiveCaptureWithCode:0
                                      message:@"Remote microphone failed to stream audio frames after retries."];
        }
    }];
}

- (void)failActiveCaptureWithCode:(NSUInteger)code message:(NSString *)message {
    KKRemotePeripheralContext *captureCtx = self.capturingPeripheralUUID.length > 0
        ? self.remoteContextsByUUID[self.capturingPeripheralUUID]
        : [self activeContext];
    if (captureCtx && ![self.activePeripheralUUID isEqualToString:captureCtx.uuidKey]) {
        [self activateContext:captureCtx];
    }
    ATVVCaptureGate gate = self.captureGate;
    ATVVCaptureDisable(&gate);
    self.captureGate = gate;
    self.keepCaptureOpen = NO;
    self.pendingMicrophoneOpen = NO;
    self.delayedHostOpenAwaitingAudio = NO;
    self.delayedHostOpenPendingCheck = NO;
    self.probePeripheralUUID = nil;
    [self cancelMicrophoneOpenTimers];
    [self.keepAliveTimer invalidate];
    self.keepAliveTimer = nil;
    [self closeMicrophoneForcefully];
    KKRemotePeripheralContext *activeCtx = [self activeContext];
    if (activeCtx) [self saveLegacyATVVStateToContext:activeCtx];
    self.capturingPeripheralUUID = nil;
    NSMutableDictionary *payload = [@{@"code": @(code)} mutableCopy];
    if (message.length > 0) payload[@"message"] = message;
    Emit(@"mic_open_error", payload);
}

- (void)start {
    if (self.central.state == CBManagerStatePoweredOn) [self discoverRemote];
    Emit(@"applications", @{ @"applications": [self installedApplications] });
}

- (void)startInputReader {
    __weak RemoteHelper *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableData *buffer = [NSMutableData data];
        NSUInteger scanOffset = 0;
        BOOL discardingOversizedLine = NO;
        uint8_t chunk[2048];
        for (;;) {
            ssize_t count = read(STDIN_FILENO, chunk, sizeof(chunk));
            if (count < 0) {
                if (errno == EINTR) continue;
                break;
            }
            if (count == 0) break;

            if (discardingOversizedLine) {
                uint8_t *nl = memchr(chunk, '\n', (size_t)count);
                if (!nl) continue;
                discardingOversizedLine = NO;
                NSUInteger afterNewline = (NSUInteger)(nl - chunk) + 1;
                if (afterNewline < (NSUInteger)count) {
                    [buffer appendBytes:(chunk + afterNewline) length:((NSUInteger)count - afterNewline)];
                }
                scanOffset = 0;
            } else {
                [buffer appendBytes:chunk length:(NSUInteger)count];
            }

            const uint8_t *bytes = (const uint8_t *)buffer.bytes;
            NSUInteger start = 0;
            NSUInteger len = buffer.length;
            for (NSUInteger i = scanOffset; i < len; i++) {
                if (bytes[i] != '\n') continue;
                NSUInteger lineLen = i - start;
                if (lineLen > 0 && lineLen <= kMaxIPCLineBytes) {
                    NSData *line = [buffer subdataWithRange:NSMakeRange(start, lineLen)];
                    NSDictionary *message = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
                    if ([message isKindOfClass:[NSDictionary class]]) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [weakSelf handleCommand:message];
                        });
                    }
                }
                start = i + 1;
            }
            if (start > 0) {
                [buffer replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
                scanOffset = buffer.length;
            } else {
                scanOffset = len;
            }
            if (buffer.length > kMaxIPCLineBytes) {
                [buffer setLength:0];
                scanOffset = 0;
                discardingOversizedLine = YES;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf shutdown];
        });
    });
}

- (void)handleCommand:(NSDictionary *)message {
    if (![message isKindOfClass:[NSDictionary class]]) return;
    NSString *type = JSONString(message, @"type");
    if (!type) return;
    if ([type isEqualToString:@"configure"]) {
        NSDictionary *config = message[@"config"];
        if (![config isKindOfClass:[NSDictionary class]]) return;
        NSDictionary *trigger = config[@"keyboardTrigger"];
        NSString *hidSource = JSONString(config, @"hidSource") ?: @"iokit";
        if ([trigger isKindOfClass:[NSDictionary class]]) {
            // Passthrough is intentionally constrained to one unmodified key.
            // The host is responsible for checking that it exactly matches the
            // input application's shortcut; the helper cannot know that setting.
            BOOL passThrough = JSONBool(trigger, @"passThrough", NO);
            BOOL captureCancelOnly = JSONBool(trigger, @"captureCancelOnly", NO);
            id rawMods = trigger[@"modifiers"];
            NSArray<NSString *> *mods = JSONStringArray(trigger, @"modifiers");
            if (self.keyboardTriggerDown && ![trigger isEqualToDictionary:self.keyboardConfig]) {
                Emit(@"keyboard_trigger_error", @{@"message": @"Release the physical trigger before changing its configuration."});
                return;
            }
            if (passThrough && ((rawMods && ![rawMods isKindOfClass:[NSArray class]]) ||
                                ([rawMods isKindOfClass:[NSArray class]] && [(NSArray *)rawMods count] != 0) ||
                                mods.count != 0 ||
                                captureCancelOnly)) {
                Emit(@"keyboard_trigger_error", @{@"message": @"Passthrough requires one unmodified key."});
                return;
            }
            self.keyboardConfig = trigger;
        }
        if ([hidSource isEqualToString:@"iokit"]) [self startHID];
        else [self stopHID];
        [self restartKeyboardTap];
        [self clearStuckSyntheticEscapeIfNeeded];
        Emit(@"configured", @{@"captureCancelOnly": @(JSONBool(self.keyboardConfig, @"captureCancelOnly", NO))});
    } else if ([type isEqualToString:@"cancel_snapnote_action"]) {
        // handleCommand is dispatched to the main queue. Clear pending before
        // acknowledging, so later shortcut/dot callbacks cannot execute.
        NSString *actionId = JSONString(message, @"actionId") ?: @"";
        BOOL prevented = actionId.length > 0 && [self.snapnotePendingActionId isEqualToString:actionId];
        BOOL shortcutSent = prevented && self.snapnoteShortcutSent;
        if (prevented) {
            self.snapnotePendingActionId = nil;
            self.snapnoteShortcutSent = NO;
        }
        Emit(@"snapnote_action_cancelled", @{@"actionId": actionId, @"prevented": @(prevented), @"shortcutSent": @(shortcutSent)});
    } else if ([type isEqualToString:@"ensure_capture"]) {
        NSString *requestedUUID = NormalizedUUIDString(message[@"peripheralUuid"]);
        KKRemotePeripheralContext *targetCtx = nil;
        if (requestedUUID.length > 0) {
            targetCtx = self.remoteContextsByUUID[requestedUUID];
        }
        if (!targetCtx && self.capturingPeripheralUUID.length > 0) {
            targetCtx = self.remoteContextsByUUID[self.capturingPeripheralUUID];
        }
        if (!targetCtx && self.activePeripheralUUID.length > 0) {
            targetCtx = self.remoteContextsByUUID[self.activePeripheralUUID];
        }
        if (!targetCtx || ![targetCtx isATVVReady]) {
            for (KKRemotePeripheralContext *candidate in self.remoteContextsByUUID.allValues) {
                if ([candidate isATVVReady]) {
                    targetCtx = candidate;
                    break;
                }
            }
        }
        if (targetCtx) {
            if (self.keepCaptureOpen &&
                self.capturingPeripheralUUID.length > 0 &&
                ![self.capturingPeripheralUUID isEqualToString:targetCtx.uuidKey]) {
                KKRemotePeripheralContext *oldCtx = self.remoteContextsByUUID[self.capturingPeripheralUUID];
                [self cancelMicrophoneOpenTimers];
                if (oldCtx) {
                    if ([self.activePeripheralUUID isEqualToString:oldCtx.uuidKey]) {
                        [self saveLegacyATVVStateToContext:oldCtx];
                    }
                    [self closeMicrophoneForcefullyOnContext:oldCtx];
                    oldCtx.delayedHostOpenAwaitingAudio = NO;
                    oldCtx.delayedHostOpenPendingCheck = NO;
                    if ([self.activePeripheralUUID isEqualToString:oldCtx.uuidKey]) {
                        self.isStreaming = NO;
                        self.delayedHostOpenAwaitingAudio = NO;
                        self.delayedHostOpenPendingCheck = NO;
                    }
                }
            }
            [self activateContext:targetCtx];
            self.capturingPeripheralUUID = targetCtx.uuidKey;
        }
        self.probePeripheralUUID = nil;
        [self clearStuckSyntheticEscapeIfNeeded];
        ATVVCaptureGate gate = self.captureGate;
        ATVVCaptureAuthorize(&gate);
        self.captureGate = gate;
        self.keepCaptureOpen = YES;
        self.micOpenRetryCount = 0;
        [self startKeepAliveTimer];
        if (self.remoteUsesDelayedHostOpenATVV && self.delayedHostOpenPendingCheck) {
            if (self.audioFrameCount == 0) {
                self.emittedAudioFrameCount = 0;
                if (!self.reopenTimer) {
                    [self scheduleDelayedHostOpenCheckAfterDelay:self.reopenDelaySeconds];
                }
            } else {
                self.delayedHostOpenPendingCheck = NO;
                if (self.emittedAudioFrameCount == 0 && !self.micOpenWatchdogTimer) {
                    [self armMicOpenWatchdog];
                }
            }
        } else if (!self.isStreaming) {
            if (!self.reopenTimer) {
                NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
                NSTimeInterval sinceStop = now - self.lastAudioStopUptime;
                self.emittedAudioFrameCount = 0;
                if (!self.remoteUsesDelayedHostOpenATVV &&
                    self.lastAudioStopUptime > 0 &&
                    sinceStop >= 0 &&
                    sinceStop < self.reopenDelaySeconds) {
                    [self scheduleReopenAfterDelay:(self.reopenDelaySeconds - sinceStop)];
                } else {
                    [self openMicrophone];
                }
            }
        } else if (self.emittedAudioFrameCount == 0) {
            [self armMicOpenWatchdog];
        }
        if (targetCtx) [self saveLegacyATVVStateToContext:targetCtx];
    } else if ([type isEqualToString:@"stop_capture"]) {
        KKRemotePeripheralContext *captureCtx = self.capturingPeripheralUUID
            ? self.remoteContextsByUUID[self.capturingPeripheralUUID]
            : [self activeContext];
        if (captureCtx) [self activateContext:captureCtx];
        ATVVCaptureGate gate = self.captureGate;
        ATVVCaptureDisable(&gate);
        self.captureGate = gate;
        self.keepCaptureOpen = NO;
        self.pendingMicrophoneOpen = NO;
        self.delayedHostOpenAwaitingAudio = NO;
        self.delayedHostOpenPendingCheck = NO;
        self.probePeripheralUUID = nil;
        [self cancelMicrophoneOpenTimers];
        [self.keepAliveTimer invalidate];
        self.keepAliveTimer = nil;
        [self closeMicrophoneForcefully];
        if (captureCtx) [self saveLegacyATVVStateToContext:captureCtx];
        self.capturingPeripheralUUID = nil;
    } else if ([type isEqualToString:@"set_escape_cancel"]) {
        BOOL enabled = JSONBool(message, @"enabled", NO);
        NSString *heldModifierKey = JSONString(message, @"heldModifierKey");
        uint16_t newHeldModifierKeyCode = UINT16_MAX;
        if (enabled && heldModifierKey.length > 0 && [self isModifierTriggerKey:heldModifierKey]) {
            newHeldModifierKeyCode = [self keyCodeForName:heldModifierKey];
        }
        BOOL heldModifierChanged = (self.activeHeldModifierKeyCode != newHeldModifierKeyCode);
        self.activeHeldModifierKeyCode = newHeldModifierKeyCode;
        if (enabled && !self.escapeCancelActive) {
            [self clearStuckSyntheticEscapeIfNeeded];
        }
        if (self.escapeCancelActive != enabled) {
            self.escapeCancelActive = enabled;
            self.escapeCancelDown = NO;
            BOOL listenConfiguredTrigger = JSONBool(self.keyboardConfig, @"enabled", NO) || JSONBool(self.keyboardConfig, @"captureCancelOnly", NO);
            if (enabled) {
                if (!self.eventTap || heldModifierChanged) {
                    [self restartKeyboardTap];
                } else {
                    Emit(@"keyboard_escape_cancel_ready", @{@"enabled": @YES});
                }
            } else {
                if (!listenConfiguredTrigger && !self.appSwitcherActive && !self.appSwitcherEscapeDown) {
                    [self teardownKeyboardTap];
                }
            }
        } else if (enabled && heldModifierChanged && self.eventTap) {
            [self restartKeyboardTap];
        }
        if (!enabled) Emit(@"keyboard_escape_cancel_ready", @{@"enabled": @NO});
    } else if ([type isEqualToString:@"app_switcher_commit"]) {
        [self finishAppSwitcher:YES];
    } else if ([type isEqualToString:@"app_switcher_cancel"]) {
        [self finishAppSwitcher:NO];
    } else if ([type isEqualToString:@"post_key"]) {
        NSString *target = JSONString(message, @"target");
        if ([target isEqualToString:@"snapnoteNewNote"]) {
            NSString *actionId = JSONString(message, @"actionId") ?: @"";
            [self prepareSnapNoteAndTriggerGlobalNewNote:actionId shortcut:JSONString(message, @"shortcut")];
        } else if ([target isEqualToString:@"appleNotesNewNote"]) {
            NSString *actionId = JSONString(message, @"actionId") ?: @"";
            NSString *tag = JSONString(message, @"tag") ?: @"";
            [self prepareAppleNotesAndCreateNewNoteWithActionId:actionId tag:tag];
        } else if ([target isEqualToString:@"typeTextAndEnter"]) {
            [self postStringAndEnter:JSONString(message, @"text") ?: @""];
        } else if ([target isEqualToString:@"typeTextOnly"]) {
            [self postStringOnly:JSONString(message, @"text") ?: @""];
        } else if (target != nil) {
            [self postTarget:target];
        } else if ([message[@"keyCode"] isKindOfClass:[NSNumber class]]) {
            NSInteger rawKeyCode = [(NSNumber *)message[@"keyCode"] integerValue];
            if (rawKeyCode >= 0 && rawKeyCode <= 127) {
                [self postKeyCode:(uint16_t)rawKeyCode modifiers:JSONStringArray(message, @"modifiers")];
            }
        }
    } else if ([type isEqualToString:@"post_key_down"] || [type isEqualToString:@"post_key_up"]) {
        NSString *target = JSONString(message, @"target");
        static NSDictionary<NSString *, NSNumber *> *passthroughTargets;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            passthroughTargets = @{
                @"space": @0x31,
                @"arrowRight": @0x7C,
                @"arrowLeft": @0x7B,
                @"arrowUp": @0x7E,
                @"arrowDown": @0x7D
            };
        });
        NSNumber *keyNum = target ? passthroughTargets[target] : nil;
        if (keyNum) {
            uint16_t keyCode = keyNum.unsignedShortValue;
            BOOL down = [type isEqualToString:@"post_key_down"];
            if (down) {
                [self.heldPassthroughKeyCodes addObject:keyNum];
            } else {
                [self.heldPassthroughKeyCodes removeObject:keyNum];
            }
            [self postKeyCode:keyCode keyDown:down flags:0];
        }
    } else if ([type isEqualToString:@"set_voice_key_enabled"]) {
        BOOL enabled = JSONBool(message, @"enabled", YES);
        self.voiceKeyCaptureEnabled = enabled;
        if ([message[@"standardEnabled"] isKindOfClass:[NSNumber class]] ||
            [message[@"jieli011bEnabled"] isKindOfClass:[NSNumber class]]) {
            self.hasPerProfileVoiceKeyGate = YES;
            self.standardVoiceKeyCaptureEnabled = JSONBool(message, @"standardEnabled", enabled);
            self.jieli011bVoiceKeyCaptureEnabled = JSONBool(message, @"jieli011bEnabled", enabled);
        } else {
            self.hasPerProfileVoiceKeyGate = NO;
            self.standardVoiceKeyCaptureEnabled = enabled;
            self.jieli011bVoiceKeyCaptureEnabled = enabled;
        }
        if (!enabled && !self.keepCaptureOpen) {
            self.voiceButtonPressed = NO;
        }
        for (KKRemotePeripheralContext *ctx in self.remoteContextsByUUID.allValues) {
            if (![self voiceKeyEnabledForContext:ctx] && !self.keepCaptureOpen) {
                ctx.voiceButtonPressed = NO;
            }
        }
    } else if ([type isEqualToString:@"choose_file"]) {
        NSString *buttonId = JSONString(message, @"buttonId");
        NSString *pickerId = JSONString(message, @"pickerId");
        if (buttonId && pickerId) {
            [self chooseFileForButton:buttonId pickerId:pickerId];
        }
    } else if ([type isEqualToString:@"scan_remote"]) {
        NSTimeInterval duration = 60.0;
        if ([message[@"duration"] isKindOfClass:[NSNumber class]]) {
            double parsed = [(NSNumber *)message[@"duration"] doubleValue];
            if (isfinite(parsed)) duration = parsed;
        }
        if (duration < 60.0) duration = 60.0;
        self.scanningEmitted = NO;
        if (self.central.state == CBManagerStatePoweredOn) {
            [self pollOrScanForRemote];
            if (![self hasAnyConnectedPeripheral] || [self hasUnconnectedMatchedHIDRemote]) {
                [self startDiscoveryWindowWithDuration:duration];
            }
        }
    } else if ([type isEqualToString:@"prompt_accessibility"]) {
        NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
        BOOL trusted = AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
        if (trusted || AXIsProcessTrusted()) {
            [self restartKeyboardTap];
        }
    } else if ([type isEqualToString:@"shutdown"]) {
        [self shutdown];
    }
}

- (NSArray<NSDictionary *> *)installedApplications {
    NSMutableArray<NSURL *> *roots = [NSMutableArray new];
    for (NSString *path in NSSearchPathForDirectoriesInDomains(NSApplicationDirectory,
            NSLocalDomainMask | NSSystemDomainMask | NSUserDomainMask, YES)) {
        NSURL *url = [NSURL fileURLWithPath:path isDirectory:YES];
        if ([[NSFileManager defaultManager] fileExistsAtPath:url.path]) [roots addObject:url];
    }
    NSURL *coreServicesApps = [NSURL fileURLWithPath:@"/System/Library/CoreServices/Applications" isDirectory:YES];
    if ([[NSFileManager defaultManager] fileExistsAtPath:coreServicesApps.path]) [roots addObject:coreServicesApps];

    NSMutableDictionary<NSString *, NSDictionary *> *byBundleId = [NSMutableDictionary new];
    NSDirectoryEnumerationOptions options = NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsPackageDescendants;
    for (NSURL *root in roots) {
        NSDirectoryEnumerator<NSURL *> *enumerator = [[NSFileManager defaultManager]
            enumeratorAtURL:root includingPropertiesForKeys:@[NSURLIsDirectoryKey]
            options:options errorHandler:^BOOL(NSURL *url, NSError *error) { return YES; }];
        for (NSURL *url in enumerator) {
            if ([url.pathExtension.lowercaseString isEqualToString:@"app"]) {
                NSBundle *bundle = [NSBundle bundleWithURL:url];
                NSDictionary *info = bundle.infoDictionary ?: @{};
                NSString *bundleId = [info[@"CFBundleIdentifier"] isKindOfClass:[NSString class]] ? info[@"CFBundleIdentifier"] : bundle.bundleIdentifier;
                if (bundleId.length > 0 && bundleId.length <= 255 &&
                    [bundleId rangeOfString:@"[^A-Za-z0-9.-]" options:NSRegularExpressionSearch].location == NSNotFound) {
                    NSString *name = [info[@"CFBundleDisplayName"] isKindOfClass:[NSString class]] ? info[@"CFBundleDisplayName"] : nil;
                    if (name.length == 0) name = [info[@"CFBundleName"] isKindOfClass:[NSString class]] ? info[@"CFBundleName"] : nil;
                    if (name.length == 0) name = url.lastPathComponent.stringByDeletingPathExtension;
                    if (!byBundleId[bundleId]) byBundleId[bundleId] = @{@"bundleId": bundleId, @"name": name};
                }
                [enumerator skipDescendants];
            } else if (enumerator.level >= 5) {
                [enumerator skipDescendants];
            }
        }
    }
    return [[byBundleId allValues] sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
}

- (void)chooseFileForButton:(NSString *)buttonId pickerId:(NSString *)pickerId {
    if (self.filePickerOpen) {
        Emit(@"file_picker_error", @{@"buttonId": buttonId, @"pickerId": pickerId, @"message": @"已有一个文件选择窗口打开。"});
        return;
    }
    self.filePickerOpen = YES;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.prompt = @"选择文件";
    panel.message = @"选择遥控器按键要打开的文件";
    [NSApp activateIgnoringOtherApps:YES];
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        self.filePickerOpen = NO;
        if (result == NSModalResponseOK && panel.URL.isFileURL) {
            Emit(@"file_selected", @{@"buttonId": buttonId, @"pickerId": pickerId,
                @"path": panel.URL.path ?: @"", @"name": panel.URL.lastPathComponent ?: @""});
        } else {
            Emit(@"file_picker_cancelled", @{@"buttonId": buttonId, @"pickerId": pickerId});
        }
    }];
}

- (KKRemotePeripheralContext *)ensureContextForUUID:(NSString *)rawUUID {
    NSString *uuidKey = NormalizedUUIDString(rawUUID);
    if (uuidKey.length == 0) return nil;
    KKRemotePeripheralContext *ctx = self.remoteContextsByUUID[uuidKey];
    if (!ctx) {
        ctx = [[KKRemotePeripheralContext alloc] initWithUUIDKey:uuidKey];
        self.remoteContextsByUUID[uuidKey] = ctx;
    }
    return ctx;
}

- (KKRemotePeripheralContext *)contextForPeripheral:(CBPeripheral *)peripheral {
    if (!peripheral) return nil;
    NSString *uuidKey = NormalizedUUIDString(peripheral.identifier.UUIDString);
    if (uuidKey.length == 0) return nil;
    KKRemotePeripheralContext *ctx = self.remoteContextsByUUID[uuidKey];
    if (ctx && ctx.peripheral == peripheral) return ctx;
    return nil;
}

- (KKRemotePeripheralContext *)activeContext {
    if (self.activePeripheralUUID.length > 0) {
        KKRemotePeripheralContext *ctx = self.remoteContextsByUUID[self.activePeripheralUUID];
        if (ctx) return ctx;
    }
    return nil;
}

- (BOOL)hasAnyConnectedPeripheral {
    for (KKRemotePeripheralContext *ctx in self.remoteContextsByUUID.allValues) {
        if (ctx.peripheral && ctx.peripheral.state == CBPeripheralStateConnected) {
            return YES;
        }
    }
    if (self.peripheral && self.peripheral.state == CBPeripheralStateConnected) {
        return YES;
    }
    return NO;
}

- (BOOL)hasUnconnectedMatchedHIDRemote {
    for (NSDictionary *meta in self.matchedHIDMetadataByDevice.allValues) {
        NSString *uuidKey = NormalizedUUIDString(meta[@"peripheralUuid"]);
        if (uuidKey.length == 0) continue;
        KKRemotePeripheralContext *ctx = self.remoteContextsByUUID[uuidKey];
        if (!ctx || !ctx.peripheral ||
            (ctx.peripheral.state != CBPeripheralStateConnected && !ctx.connectAttemptPending)) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)hasAnyConnectedOrConnectingPeripheral {
    for (KKRemotePeripheralContext *ctx in self.remoteContextsByUUID.allValues) {
        if (ctx.peripheral &&
            (ctx.peripheral.state == CBPeripheralStateConnected || ctx.connectAttemptPending)) {
            return YES;
        }
    }
    if (self.peripheral &&
        (self.peripheral.state == CBPeripheralStateConnected || self.connectAttemptPending)) {
        return YES;
    }
    return NO;
}

- (BOOL)isContextJieLi011B:(KKRemotePeripheralContext *)ctx {
    if (!ctx) return NO;
    return ctx.remoteDetailedVariant == KKGoogleDetailedVariantG9N9NJieLi011B ||
        ctx.remoteVariant == KKGoogleRemoteVariantConsumerCloneB ||
        ctx.hidVersionNumber == KK_GOOGLE_REMOTE_REV_CLONE_B ||
        ctx.disHIDVersion == KK_GOOGLE_REMOTE_REV_CLONE_B ||
        (ctx.capsVersion == KK_ATVV_VERSION_1_0 && ctx.frameSize == 247);
}

- (BOOL)voiceKeyEnabledForContext:(KKRemotePeripheralContext *)ctx {
    if (!ctx || !self.hasPerProfileVoiceKeyGate) {
        return self.voiceKeyCaptureEnabled;
    }
    return [self isContextJieLi011B:ctx]
        ? self.jieli011bVoiceKeyCaptureEnabled
        : self.standardVoiceKeyCaptureEnabled;
}

- (void)saveLegacyATVVStateToContext:(KKRemotePeripheralContext *)ctx {
    if (!ctx) return;
    ctx.capsVersion = self.capsVersion;
    ctx.codec = self.codec;
    ctx.frameSize = self.frameSize;
    ctx.streamID = self.streamID;
    ctx.sequence = self.sequence;
    ctx.predictor = self.predictor;
    ctx.stepIndex = self.stepIndex;
    ctx.previous8kSample = self.previous8kSample;
    ctx.hasPendingSyncBeforeStart = self.hasPendingSyncBeforeStart;
    ctx.isStreaming = self.isStreaming;
    ctx.delayedHostOpenAwaitingAudio = self.delayedHostOpenAwaitingAudio;
    ctx.delayedHostOpenPendingCheck = self.delayedHostOpenPendingCheck;
    ctx.voiceButtonPressed = self.voiceButtonPressed;
    ctx.lastVoicePressUptime = self.lastVoicePressUptime;
    ctx.lastAudioStopUptime = self.lastAudioStopUptime;
    ctx.lastAudioFrameUptime = self.lastAudioFrameUptime;
    ctx.audioFrameCount = self.audioFrameCount;
    ctx.emittedAudioFrameCount = self.emittedAudioFrameCount;
}

- (void)activateContext:(KKRemotePeripheralContext *)ctx {
    if (!ctx) {
        self.activePeripheralUUID = nil;
        return;
    }
    BOOL sameContext = (self.activePeripheralUUID.length > 0 &&
                        [self.activePeripheralUUID isEqualToString:ctx.uuidKey]);
    if (self.activePeripheralUUID.length > 0 && !sameContext) {
        KKRemotePeripheralContext *prev = self.remoteContextsByUUID[self.activePeripheralUUID];
        if (prev) {
            [self saveLegacyATVVStateToContext:prev];
        }
    }
    self.activePeripheralUUID = ctx.uuidKey;
    self.peripheral = ctx.peripheral;
    self.commandCharacteristic = ctx.commandCharacteristic;
    self.audioCharacteristic = ctx.audioCharacteristic;
    self.controlCharacteristic = ctx.controlCharacteristic;
    self.batteryCharacteristic = ctx.batteryCharacteristic;
    self.peripheralMatchedViaATVV = ctx.matchedViaATVV;
    self.connectAttemptPending = ctx.connectAttemptPending;
    self.audioNotificationReady = ctx.audioNotificationReady;
    self.controlNotificationReady = ctx.controlNotificationReady;
    self.capabilityRequestOutstanding = ctx.capabilityRequestOutstanding;
    self.disManufacturerName = ctx.disManufacturerName;
    self.disModelNumber = ctx.disModelNumber;
    self.disFirmwareRevision = ctx.disFirmwareRevision;
    self.disHardwareRevision = ctx.disHardwareRevision;
    self.disVendorID = ctx.disVendorID;
    self.disProductID = ctx.disProductID;
    self.disHIDVersion = ctx.disHIDVersion;
    self.hasDISPnPID = ctx.hasDISPnPID;
    self.hidVendorID = ctx.hidVendorID;
    self.hidProductID = ctx.hidProductID;
    self.hidVersionNumber = ctx.hidVersionNumber;
    self.hasHIDVersionNumber = ctx.hasHIDVersionNumber;
    self.hidProductName = ctx.hidProductName;
    self.hidManufacturerName = ctx.hidManufacturerName;
    self.hidDeclaresPrivilegedInput = ctx.hidDeclaresPrivilegedInput;
    self.remoteVariant = ctx.remoteVariant;
    self.remoteModelFamily = ctx.remoteModelFamily;
    self.remoteDetailedVariant = ctx.remoteDetailedVariant;
    self.requiresBtleLogRecovery = ctx.requiresBtleLogRecovery;
    self.remoteUsesDelayedHostOpenATVV = ctx.remoteUsesDelayedHostOpenATVV;
    self.hasSilent60sCutoffQuirk = ctx.hasSilent60sCutoffQuirk;
    if (sameContext) {
        // Keep live self ATVV fields intact and sync them back to ctx instead of overwriting self with stale ctx fields.
        [self saveLegacyATVVStateToContext:ctx];
    } else {
        self.capsVersion = ctx.capsVersion;
        self.codec = ctx.codec;
        self.frameSize = ctx.frameSize;
        self.streamID = ctx.streamID;
        self.sequence = ctx.sequence;
        self.predictor = ctx.predictor;
        self.stepIndex = ctx.stepIndex;
        self.previous8kSample = ctx.previous8kSample;
        self.hasPendingSyncBeforeStart = ctx.hasPendingSyncBeforeStart;
        self.isStreaming = ctx.isStreaming;
        self.delayedHostOpenAwaitingAudio = ctx.delayedHostOpenAwaitingAudio;
        self.delayedHostOpenPendingCheck = ctx.delayedHostOpenPendingCheck;
        self.voiceButtonPressed = ctx.voiceButtonPressed;
        self.lastVoicePressUptime = ctx.lastVoicePressUptime;
        self.lastAudioStopUptime = ctx.lastAudioStopUptime;
        self.lastAudioFrameUptime = ctx.lastAudioFrameUptime;
        self.audioFrameCount = ctx.audioFrameCount;
        self.emittedAudioFrameCount = ctx.emittedAudioFrameCount;
    }
}

static KKGoogleRemoteProfile KKResolveProfileFields(
    uint16_t vendorId,
    uint16_t productId,
    uint16_t hidVersion,
    BOOL hasDISPnPID,
    uint16_t rawHidVendorId,
    NSString *productName,
    NSString *manufacturer,
    NSString *disModelNumber,
    NSString *disFirmwareRevision,
    BOOL hidDeclaresPrivilegedInput,
    NSInteger capsVersion,
    NSInteger frameSize,
    BOOL matchedViaATVV,
    KKGoogleRemoteVariant *ioVariant,
    KKGoogleModelFamily *outModelFamily,
    KKGoogleDetailedVariant *outDetailedVariant,
    BOOL *outRequiresBtleLogRecovery,
    BOOL *ioUsesDelayedHostOpenATVV,
    BOOL *ioHasSilent60sCutoffQuirk
) {
    BOOL hasATVV = matchedViaATVV || capsVersion != 0;
    KKGoogleRemoteProfile profile = KKGoogleClassifyRemoteProfile(
        vendorId,
        productId,
        hidVersion,
        productName.UTF8String,
        manufacturer.UTF8String,
        disModelNumber.UTF8String,
        disFirmwareRevision.UTF8String,
        hidDeclaresPrivilegedInput,
        (uint16_t)(frameSize > 0 ? frameSize : 0),
        hasATVV
    );

    if (outModelFamily) *outModelFamily = profile.modelFamily;
    if (outDetailedVariant) *outDetailedVariant = profile.detailedVariant;
    if (ioVariant && profile.legacyVariant != KKGoogleRemoteVariantUnknown) {
        *ioVariant = profile.legacyVariant;
    }
    if (outRequiresBtleLogRecovery) *outRequiresBtleLogRecovery = profile.requiresBtleLogRecovery;

    KKGoogleRemoteVariant effectiveVariant = ioVariant ? *ioVariant : profile.legacyVariant;
    if (profile.usesDelayedHostOpenATVV ||
        effectiveVariant == KKGoogleRemoteVariantConsumerCloneB ||
        (capsVersion == KK_ATVV_VERSION_1_0 && frameSize == 247)) {
        if (ioUsesDelayedHostOpenATVV) *ioUsesDelayedHostOpenATVV = YES;
        if (ioHasSilent60sCutoffQuirk) *ioHasSilent60sCutoffQuirk = YES;
    } else if (capsVersion != 0 || rawHidVendorId != 0 || hasDISPnPID) {
        if (ioUsesDelayedHostOpenATVV) *ioUsesDelayedHostOpenATVV = NO;
        if (ioHasSilent60sCutoffQuirk) *ioHasSilent60sCutoffQuirk = NO;
    }

    return profile;
}

static NSDictionary *KKBuildDeviceMetadataPayload(
    KKGoogleRemoteProfile profile,
    NSString *peripheralUuid,
    NSString *name,
    NSString *manufacturer,
    NSString *disModelNumber,
    NSString *disFirmwareRevision,
    NSString *disHardwareRevision,
    uint16_t vendorId,
    uint16_t productId,
    BOOL hasVersion,
    uint16_t hidVersion,
    NSInteger capsVersion,
    NSInteger frameSize,
    NSInteger codec,
    BOOL includeATVV
) {
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];

    if (peripheralUuid.length > 0) payload[@"peripheralUuid"] = peripheralUuid;
    if (name.length > 0) payload[@"name"] = name;

    if (profile.modelFamily != KKGoogleModelFamilyUnknown) {
        payload[@"modelFamily"] = @(KKGoogleModelFamilyName(profile.modelFamily));
    }
    if (profile.detailedVariant != KKGoogleDetailedVariantUnknown) {
        payload[@"variant"] = @(KKGoogleDetailedVariantName(profile.detailedVariant));
    }

    if (manufacturer.length > 0) payload[@"manufacturer"] = manufacturer;
    if (disModelNumber.length > 0) payload[@"modelNumber"] = disModelNumber;
    if (disFirmwareRevision.length > 0) payload[@"firmwareRevision"] = disFirmwareRevision;
    if (disHardwareRevision.length > 0) payload[@"hardwareRevision"] = disHardwareRevision;

    if (vendorId != 0) payload[@"vendorId"] = @(vendorId);
    if (productId != 0) payload[@"productId"] = @(productId);
    if (hasVersion) payload[@"hidVersion"] = @(hidVersion);

    payload[@"requiresBtleLogRecovery"] = @(profile.requiresBtleLogRecovery);

    if (capsVersion != 0) {
        payload[@"protocolVersion"] = capsVersion == 0x0100 ? @"1.0" : @"0.4";
        payload[@"frameSize"] = @(frameSize);
        if (includeATVV) {
            payload[@"sampleRate"] = @(codec == 0x02 ? 16000 : 8000);
        }
    }
    return [payload copy];
}

- (KKGoogleRemoteProfile)recomputeProfileForContext:(KKRemotePeripheralContext *)ctx {
    uint16_t vendorId = ctx.hasDISPnPID ? ctx.disVendorID : ctx.hidVendorID;
    uint16_t productId = ctx.hasDISPnPID ? ctx.disProductID : ctx.hidProductID;
    uint16_t hidVersion = ctx.hasDISPnPID ? ctx.disHIDVersion : ctx.hidVersionNumber;
    NSString *productName = ctx.peripheral.name.length > 0 ? ctx.peripheral.name : ctx.hidProductName;
    NSString *manufacturer = ctx.disManufacturerName.length > 0 ? ctx.disManufacturerName : ctx.hidManufacturerName;

    KKGoogleRemoteVariant variant = ctx.remoteVariant;
    KKGoogleModelFamily modelFamily = ctx.remoteModelFamily;
    KKGoogleDetailedVariant detailedVariant = ctx.remoteDetailedVariant;
    BOOL requiresBtleLogRecovery = ctx.requiresBtleLogRecovery;
    BOOL usesDelayedHostOpenATVV = ctx.remoteUsesDelayedHostOpenATVV;
    BOOL hasSilent60sCutoffQuirk = ctx.hasSilent60sCutoffQuirk;

    KKGoogleRemoteProfile profile = KKResolveProfileFields(
        vendorId,
        productId,
        hidVersion,
        ctx.hasDISPnPID,
        ctx.hidVendorID,
        productName,
        manufacturer,
        ctx.disModelNumber,
        ctx.disFirmwareRevision,
        ctx.hidDeclaresPrivilegedInput,
        ctx.capsVersion,
        ctx.frameSize,
        ctx.matchedViaATVV,
        &variant,
        &modelFamily,
        &detailedVariant,
        &requiresBtleLogRecovery,
        &usesDelayedHostOpenATVV,
        &hasSilent60sCutoffQuirk
    );

    ctx.remoteVariant = variant;
    ctx.remoteModelFamily = modelFamily;
    ctx.remoteDetailedVariant = detailedVariant;
    ctx.requiresBtleLogRecovery = requiresBtleLogRecovery;
    ctx.remoteUsesDelayedHostOpenATVV = usesDelayedHostOpenATVV;
    ctx.hasSilent60sCutoffQuirk = hasSilent60sCutoffQuirk;

    if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
        self.remoteModelFamily = ctx.remoteModelFamily;
        self.remoteDetailedVariant = ctx.remoteDetailedVariant;
        self.remoteVariant = ctx.remoteVariant;
        self.requiresBtleLogRecovery = ctx.requiresBtleLogRecovery;
        self.remoteUsesDelayedHostOpenATVV = ctx.remoteUsesDelayedHostOpenATVV;
        self.hasSilent60sCutoffQuirk = ctx.hasSilent60sCutoffQuirk;
    }

    return profile;
}

- (NSDictionary *)metadataPayloadForContext:(KKRemotePeripheralContext *)ctx includeATVV:(BOOL)includeATVV {
    KKGoogleRemoteProfile profile = [self recomputeProfileForContext:ctx];
    uint16_t vendorId = ctx.hasDISPnPID ? ctx.disVendorID : ctx.hidVendorID;
    uint16_t productId = ctx.hasDISPnPID ? ctx.disProductID : ctx.hidProductID;
    BOOL hasVersion = ctx.hasDISPnPID || ctx.hasHIDVersionNumber;
    uint16_t hidVersion = ctx.hasDISPnPID ? ctx.disHIDVersion : ctx.hidVersionNumber;
    return KKBuildDeviceMetadataPayload(
        profile,
        ctx.uuidKey,
        ctx.peripheral.name.length > 0 ? ctx.peripheral.name : ctx.hidProductName,
        ctx.disManufacturerName.length > 0 ? ctx.disManufacturerName : ctx.hidManufacturerName,
        ctx.disModelNumber,
        ctx.disFirmwareRevision,
        ctx.disHardwareRevision,
        vendorId,
        productId,
        hasVersion,
        hidVersion,
        ctx.capsVersion,
        ctx.frameSize,
        ctx.codec,
        includeATVV
    );
}

- (KKGoogleRemoteProfile)recomputeResolvedRemoteProfile {
    uint16_t vendorId = self.hasDISPnPID ? self.disVendorID : self.hidVendorID;
    uint16_t productId = self.hasDISPnPID ? self.disProductID : self.hidProductID;
    uint16_t hidVersion = self.hasDISPnPID ? self.disHIDVersion : self.hidVersionNumber;
    NSString *productName = self.peripheral.name.length > 0 ? self.peripheral.name : self.hidProductName;
    NSString *manufacturer = self.disManufacturerName.length > 0 ? self.disManufacturerName : self.hidManufacturerName;

    KKGoogleRemoteVariant variant = self.remoteVariant;
    KKGoogleModelFamily modelFamily = self.remoteModelFamily;
    KKGoogleDetailedVariant detailedVariant = self.remoteDetailedVariant;
    BOOL requiresBtleLogRecovery = self.requiresBtleLogRecovery;
    BOOL usesDelayedHostOpenATVV = self.remoteUsesDelayedHostOpenATVV;
    BOOL hasSilent60sCutoffQuirk = self.hasSilent60sCutoffQuirk;

    KKGoogleRemoteProfile profile = KKResolveProfileFields(
        vendorId,
        productId,
        hidVersion,
        self.hasDISPnPID,
        self.hidVendorID,
        productName,
        manufacturer,
        self.disModelNumber,
        self.disFirmwareRevision,
        self.hidDeclaresPrivilegedInput,
        self.capsVersion,
        self.frameSize,
        self.peripheralMatchedViaATVV,
        &variant,
        &modelFamily,
        &detailedVariant,
        &requiresBtleLogRecovery,
        &usesDelayedHostOpenATVV,
        &hasSilent60sCutoffQuirk
    );

    self.remoteVariant = variant;
    self.remoteModelFamily = modelFamily;
    self.remoteDetailedVariant = detailedVariant;
    self.requiresBtleLogRecovery = requiresBtleLogRecovery;
    self.remoteUsesDelayedHostOpenATVV = usesDelayedHostOpenATVV;
    self.hasSilent60sCutoffQuirk = hasSilent60sCutoffQuirk;

    return profile;
}

- (NSDictionary *)currentDeviceMetadataPayloadIncludingATVV:(BOOL)includeATVV {
    KKGoogleRemoteProfile profile = [self recomputeResolvedRemoteProfile];
    uint16_t vendorId = self.hasDISPnPID ? self.disVendorID : self.hidVendorID;
    uint16_t productId = self.hasDISPnPID ? self.disProductID : self.hidProductID;
    BOOL hasVersion = self.hasDISPnPID || self.hasHIDVersionNumber;
    uint16_t hidVersion = self.hasDISPnPID ? self.disHIDVersion : self.hidVersionNumber;
    return KKBuildDeviceMetadataPayload(
        profile,
        self.peripheral.identifier.UUIDString,
        self.peripheral.name.length > 0 ? self.peripheral.name : self.hidProductName,
        self.disManufacturerName.length > 0 ? self.disManufacturerName : self.hidManufacturerName,
        self.disModelNumber,
        self.disFirmwareRevision,
        self.disHardwareRevision,
        vendorId,
        productId,
        hasVersion,
        hidVersion,
        self.capsVersion,
        self.frameSize,
        self.codec,
        includeATVV
    );
}

- (NSDictionary *)hidConnectedPayloadForVendorId:(uint16_t)vendorId
                                       productId:(uint16_t)productId
                                   versionNumber:(uint16_t)versionNumber
                                         product:(NSString *)product
                                    manufacturer:(NSString *)manufacturer
                                      privileged:(BOOL)privileged
                                      profileOut:(KKGoogleRemoteProfile *)profileOut {
    KKGoogleRemoteProfile profile = KKGoogleClassifyRemoteProfile(
        vendorId,
        productId,
        versionNumber,
        product.UTF8String,
        manufacturer.UTF8String,
        self.disModelNumber.UTF8String,
        self.disFirmwareRevision.UTF8String,
        privileged,
        (uint16_t)(self.frameSize > 0 ? self.frameSize : 0),
        self.peripheralMatchedViaATVV || self.capsVersion != 0
    );
    if (profileOut) *profileOut = profile;
    return @{
        @"vendorId": @(vendorId),
        @"productId": @(productId),
        @"versionNumber": @(versionNumber),
        @"product": product ?: @"",
        @"manufacturer": manufacturer ?: @"",
        @"modelFamily": @(KKGoogleModelFamilyName(profile.modelFamily)),
        @"variant": @(KKGoogleDetailedVariantName(profile.detailedVariant)),
        @"requiresBtleLogRecovery": @(profile.requiresBtleLogRecovery)
    };
}

- (void)applyActiveHIDMetadataFromDictionary:(NSDictionary *)meta {
    if (!meta) {
        self.hidVendorID = 0;
        self.hidProductID = 0;
        self.hidVersionNumber = 0;
        self.hasHIDVersionNumber = NO;
        self.hidProductName = nil;
        self.hidManufacturerName = nil;
        self.hidDeclaresPrivilegedInput = NO;
        self.remoteVariant = KKGoogleRemoteVariantUnknown;
        [self recomputeResolvedRemoteProfile];
        return;
    }
    self.hidVendorID = (uint16_t)[meta[@"vendorId"] unsignedIntValue];
    self.hidProductID = (uint16_t)[meta[@"productId"] unsignedIntValue];
    NSNumber *ver = meta[@"versionNumber"];
    self.hasHIDVersionNumber = (ver != nil);
    self.hidVersionNumber = ver ? (uint16_t)ver.unsignedIntValue : 0;
    self.hidProductName = [meta[@"product"] isKindOfClass:[NSString class]] ? meta[@"product"] : nil;
    self.hidManufacturerName = [meta[@"manufacturer"] isKindOfClass:[NSString class]] ? meta[@"manufacturer"] : nil;
    self.hidDeclaresPrivilegedInput = [meta[@"privileged"] boolValue];
    [self recomputeResolvedRemoteProfile];
}

- (BOOL)configureMatchedHIDDevice:(IOHIDDeviceRef)device metadataOut:(NSDictionary **)metadataOut {
    if (!device) return NO;
    NSValue *deviceKey = [NSValue valueWithPointer:device];
    if ([self.matchedHIDDevices containsObject:deviceKey]) {
        return NO;
    }
    id rawVendor = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDVendorIDKey));
    id rawProduct = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDProductIDKey));
    id rawVersion = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDVersionNumberKey));
    id rawProductName = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDProductKey));
    id rawManufacturer = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDManufacturerKey));
    id rawTransport = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDTransportKey));
    id rawPage = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDPrimaryUsagePageKey));
    id rawUsage = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDPrimaryUsageKey));
    id rawPairs = (__bridge id)IOHIDDeviceGetProperty(device, CFSTR(kIOHIDDeviceUsagePairsKey));

    NSNumber *vendorNum = [rawVendor isKindOfClass:[NSNumber class]] ? rawVendor : nil;
    NSNumber *productNum = [rawProduct isKindOfClass:[NSNumber class]] ? rawProduct : nil;
    NSNumber *versionNum = [rawVersion isKindOfClass:[NSNumber class]] ? rawVersion : nil;
    NSString *productName = [rawProductName isKindOfClass:[NSString class]] ? rawProductName : nil;
    NSString *manufacturer = [rawManufacturer isKindOfClass:[NSString class]] ? rawManufacturer : nil;
    NSString *transport = [rawTransport isKindOfClass:[NSString class]] ? rawTransport : nil;
    NSNumber *primaryPage = [rawPage isKindOfClass:[NSNumber class]] ? rawPage : nil;
    NSNumber *primaryUsage = [rawUsage isKindOfClass:[NSNumber class]] ? rawUsage : nil;
    NSArray *usagePairs = [rawPairs isKindOfClass:[NSArray class]] ? rawPairs : nil;

    uint16_t vendorId = vendorNum ? (uint16_t)vendorNum.unsignedIntValue : 0;
    uint16_t productId = productNum ? (uint16_t)productNum.unsignedIntValue : 0;
    uint16_t versionNumber = versionNum ? (uint16_t)versionNum.unsignedIntValue : 0;
    BOOL isConsumerOrKeyboard = HIDUsagePairsDeclareConsumerOrKeyboard(primaryPage, primaryUsage, usagePairs);

    if (!KKGoogleHIDDeviceShouldMatch(
            vendorId,
            productId,
            productName.UTF8String,
            manufacturer.UTF8String,
            transport.UTF8String,
            isConsumerOrKeyboard)) {
        return NO;
    }

    BOOL privileged = HIDUsagePairsDeclarePrivilegedInput(primaryPage, primaryUsage, usagePairs);
    NSString *peripheralUuid = PeripheralUUIDForHIDDevice(device);
    KKRemotePeripheralContext *ctx = peripheralUuid.length > 0
        ? [self ensureContextForUUID:peripheralUuid]
        : nil;

    KKGoogleRemoteProfile profile = KKGoogleClassifyRemoteProfile(
        vendorId,
        productId,
        versionNumber,
        productName.UTF8String,
        manufacturer.UTF8String,
        ctx ? ctx.disModelNumber.UTF8String : (self.remoteContextsByUUID.count == 0 ? self.disModelNumber.UTF8String : NULL),
        ctx ? ctx.disFirmwareRevision.UTF8String : (self.remoteContextsByUUID.count == 0 ? self.disFirmwareRevision.UTF8String : NULL),
        privileged,
        (uint16_t)(ctx ? (ctx.frameSize > 0 ? ctx.frameSize : 0) : (self.remoteContextsByUUID.count == 0 && self.frameSize > 0 ? self.frameSize : 0)),
        ctx ? (ctx.matchedViaATVV || ctx.capsVersion != 0) : (self.remoteContextsByUUID.count == 0 && (self.peripheralMatchedViaATVV || self.capsVersion != 0))
    );

    NSMutableDictionary *mutablePayload = [@{
        @"vendorId": @(vendorId),
        @"productId": @(productId),
        @"versionNumber": @(versionNumber),
        @"product": productName ?: @"",
        @"manufacturer": manufacturer ?: @"",
        @"modelFamily": @(KKGoogleModelFamilyName(profile.modelFamily)),
        @"variant": @(KKGoogleDetailedVariantName(profile.detailedVariant)),
        @"requiresBtleLogRecovery": @(profile.requiresBtleLogRecovery)
    } mutableCopy];
    if (peripheralUuid.length > 0) {
        mutablePayload[@"peripheralUuid"] = peripheralUuid;
    }
    NSDictionary *hidPayload = [mutablePayload copy];
    if (metadataOut) *metadataOut = hidPayload;

    [self.matchedHIDDevices addObject:deviceKey];
    NSMutableDictionary *storedMeta = [hidPayload mutableCopy];
    storedMeta[@"privileged"] = @(privileged);
    self.matchedHIDMetadataByDevice[deviceKey] = [storedMeta copy];

    if (ctx) {
        [ctx.hidDeviceKeys addObject:deviceKey];
        ctx.hadHIDDevice = YES;
        BOOL keepExistingClone = (ctx.remoteVariant == KKGoogleRemoteVariantConsumerCloneB &&
                                  profile.legacyVariant != KKGoogleRemoteVariantConsumerCloneB &&
                                  ctx.hidVendorID == vendorId &&
                                  ctx.hidProductID == productId);
        if (!keepExistingClone) {
            ctx.hidVendorID = vendorId;
            ctx.hidProductID = productId;
            ctx.hasHIDVersionNumber = (versionNum != nil);
            ctx.hidVersionNumber = versionNumber;
            ctx.hidProductName = productName;
            ctx.hidManufacturerName = manufacturer;
            ctx.hidDeclaresPrivilegedInput = privileged;
            [self recomputeProfileForContext:ctx];
        }
        if (self.activePeripheralUUID.length == 0 || [self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
            [self activateContext:ctx];
        }
    } else {
        // Legacy fallback when IOHIDDevice has no PhysicalDeviceUniqueID
        BOOL keepExistingClone = (self.remoteVariant == KKGoogleRemoteVariantConsumerCloneB &&
                                  profile.legacyVariant != KKGoogleRemoteVariantConsumerCloneB &&
                                  self.hidVendorID == vendorId &&
                                  self.hidProductID == productId);
        if (!keepExistingClone) {
            [self applyActiveHIDMetadataFromDictionary:storedMeta];
        }
    }

    // Only seize verified non-privileged G9N9N Consumer Control remotes (e.g. 0x0110).
    // Open 0x011B / JieLi clones, privileged Keyboard/Mouse devices, GY3LE, and all
    // Android TV lookalikes strictly in shared mode (kIOHIDOptionsTypeNone) so we never
    // trigger kIOReturnNotPrivileged or hijack system keyboards.
    if (!profile.shouldSeizeHID || privileged) {
        IOReturn openResult = IOHIDDeviceOpen(device, kIOHIDOptionsTypeNone);
        if (openResult != kIOReturnSuccess) {
            Log([NSString stringWithFormat:@"IOHIDDeviceOpen(shared) failed: 0x%08X", (uint32_t)openResult]);
        }
        return YES;
    }
    IOReturn seizeResult = IOHIDDeviceOpen(device, kIOHIDOptionsTypeSeizeDevice);
    if (seizeResult == kIOReturnSuccess) {
        CFRetain(device);
        [self.seizedHIDDevices addObject:deviceKey];
    } else {
        Log([NSString stringWithFormat:@"IOHIDDeviceOpen(seize) returned 0x%08X; falling back to shared mode", (uint32_t)seizeResult]);
        IOReturn fallbackResult = IOHIDDeviceOpen(device, kIOHIDOptionsTypeNone);
        if (fallbackResult != kIOReturnSuccess) {
            Log([NSString stringWithFormat:@"IOHIDDeviceOpen(shared fallback) failed: 0x%08X", (uint32_t)fallbackResult]);
        }
    }
    return YES;
}

- (void)handleRemovedHIDDevice:(IOHIDDeviceRef)device {
    NSString *removedUUID = nil;
    if (device) {
        NSValue *deviceKey = [NSValue valueWithPointer:device];
        if (![self.matchedHIDDevices containsObject:deviceKey]) {
            return;
        }
        if ([self.seizedHIDDevices containsObject:deviceKey]) {
            [self.seizedHIDDevices removeObject:deviceKey];
            CFRelease(device);
        }
        NSDictionary *storedMeta = self.matchedHIDMetadataByDevice[deviceKey];
        removedUUID = NormalizedUUIDString(storedMeta[@"peripheralUuid"]);
        [self.matchedHIDDevices removeObject:deviceKey];
        [self.matchedHIDMetadataByDevice removeObjectForKey:deviceKey];
        if (removedUUID.length > 0) {
            KKRemotePeripheralContext *ctx = self.remoteContextsByUUID[removedUUID];
            if (ctx) {
                [ctx.hidDeviceKeys removeObject:deviceKey];
                if (ctx.hidDeviceKeys.count == 0) {
                    ctx.hidVendorID = 0;
                    ctx.hidProductID = 0;
                    ctx.hidVersionNumber = 0;
                    ctx.hasHIDVersionNumber = NO;
                    ctx.hidProductName = nil;
                    ctx.hidManufacturerName = nil;
                    ctx.hidDeclaresPrivilegedInput = NO;
                    ctx.lastUsage = nil;
                    if (ctx.peripheral == nil) {
                        [self.remoteContextsByUUID removeObjectForKey:removedUUID];
                    } else {
                        [self recomputeProfileForContext:ctx];
                    }
                    if (self.matchedHIDDevices.count > 0) {
                        Emit(@"hid_disconnected", @{@"peripheralUuid": removedUUID});
                    }
                }
            }
        }
    }
    if (self.matchedHIDDevices.count > 0) {
        if (removedUUID.length > 0 && [self.activePeripheralUUID isEqualToString:removedUUID] &&
            self.remoteContextsByUUID[removedUUID] == nil) {
            KKRemotePeripheralContext *replacement = self.remoteContextsByUUID.allValues.firstObject;
            if (replacement) {
                [self activateContext:replacement];
            }
        } else if (self.remoteContextsByUUID.count == 0) {
            NSValue *remainingKey = self.matchedHIDDevices.anyObject;
            [self applyActiveHIDMetadataFromDictionary:self.matchedHIDMetadataByDevice[remainingKey]];
        }
        return;
    }
    Emit(@"hid_disconnected", removedUUID.length > 0 ? @{@"peripheralUuid": removedUUID} : @{});
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.matchedHIDDevices.count > 0) {
            if (self.remoteContextsByUUID.count == 0) {
                NSValue *remainingKey = self.matchedHIDDevices.anyObject;
                [self applyActiveHIDMetadataFromDictionary:self.matchedHIDMetadataByDevice[remainingKey]];
            }
            return;
        }
        if (![self refreshHIDDevicePresence]) {
            [self applyActiveHIDMetadataFromDictionary:nil];
            [self releasePeripheralForSystemPairingIfNeeded];
        }
    });
}

- (void)startHID {
    if (self.hidManager) return;
    IOHIDManagerRef manager = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    NSArray<NSDictionary *> *matchingCriteria = @[
        @{ [NSString stringWithUTF8String:kIOHIDVendorIDKey]: @(KK_GOOGLE_REMOTE_VENDOR_ID) },
        @{
            [NSString stringWithUTF8String:kIOHIDDeviceUsagePageKey]: @(kHIDPage_Consumer),
            [NSString stringWithUTF8String:kIOHIDDeviceUsageKey]: @(kHIDUsage_Csmr_ConsumerControl)
        }
    ];
    IOHIDManagerSetDeviceMatchingMultiple(manager, (__bridge CFArrayRef)matchingCriteria);
    void *context = (__bridge void *)self;
    IOHIDManagerRegisterDeviceMatchingCallback(manager, HIDDeviceMatchedCallback, context);
    IOHIDManagerRegisterDeviceRemovalCallback(manager, HIDDeviceRemovedCallback, context);
    IOHIDManagerRegisterInputReportCallback(manager, HIDInputReportCallback, context);
    IOHIDManagerRegisterInputValueCallback(manager, HIDInputValueCallback, context);
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), kCFRunLoopCommonModes);
    // Open the manager in shared mode so keyboard-class remotes and unrelated
    // Consumer Control devices never fail with kIOReturnNotPrivileged (0xe00002c1);
    // verified non-privileged G9N9N Consumer Control remotes are upgraded to seized
    // mode per device inside configureMatchedHIDDevice:metadataOut:.
    IOReturn result = IOHIDManagerOpen(manager, kIOHIDOptionsTypeNone);
    if (result == kIOReturnSuccess) {
        self.hidManager = manager;
        Emit(@"hid_listening", @{});
        NSMutableArray<NSDictionary *> *connectedPayloads = [NSMutableArray array];
        CFSetRef devices = IOHIDManagerCopyDevices(manager);
        if (devices) {
            CFIndex count = CFSetGetCount(devices);
            if (count > 0) {
                const void **values = calloc((size_t)count, sizeof(const void *));
                if (values) {
                    CFSetGetValues(devices, values);
                    for (CFIndex i = 0; i < count; i++) {
                        NSDictionary *payload = nil;
                        if ([self configureMatchedHIDDevice:(IOHIDDeviceRef)values[i] metadataOut:&payload] && payload) {
                            [connectedPayloads addObject:payload];
                        }
                    }
                    free(values);
                }
            }
            CFRelease(devices);
        }
        if ([self refreshHIDDevicePresence]) {
            for (NSDictionary *payload in connectedPayloads) {
                Emit(@"hid_connected", payload);
            }
            if (self.central.state == CBManagerStatePoweredOn) {
                [self pollOrScanForRemote];
                if (![self hasAnyConnectedPeripheral] || [self hasUnconnectedMatchedHIDRemote]) {
                    [self startDiscoveryWindowWithDuration:15.0];
                }
            }
        }
    } else {
        Log([NSString stringWithFormat:@"IOHIDManagerOpen failed: 0x%08X", (uint32_t)result]);
        Emit(@"permission_required", @{@"permission": @"input-monitoring"});
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), kCFRunLoopCommonModes);
        CFRelease(manager);
    }
}

- (void)stopHID {
    [self releaseAllHeldPassthroughKeys];
    if (!self.hidManager) return;
    for (NSValue *deviceKey in [self.seizedHIDDevices copy]) {
        IOHIDDeviceRef dev = (IOHIDDeviceRef)deviceKey.pointerValue;
        if (dev) {
            IOHIDDeviceClose(dev, kIOHIDOptionsTypeNone);
            CFRelease(dev);
        }
    }
    [self.seizedHIDDevices removeAllObjects];
    IOHIDManagerUnscheduleFromRunLoop(self.hidManager, CFRunLoopGetMain(), kCFRunLoopCommonModes);
    IOHIDManagerClose(self.hidManager, kIOHIDOptionsTypeNone);
    CFRelease(self.hidManager);
    self.hidManager = NULL;
    [self.matchedHIDDevices removeAllObjects];
    [self.matchedHIDMetadataByDevice removeAllObjects];
    self.hidDevicePresent = NO;
    NSMutableArray<NSString *> *orphanedUUIDs = [NSMutableArray array];
    for (NSString *uuidKey in self.remoteContextsByUUID) {
        KKRemotePeripheralContext *ctx = self.remoteContextsByUUID[uuidKey];
        [ctx.hidDeviceKeys removeAllObjects];
        ctx.hidVendorID = 0;
        ctx.hidProductID = 0;
        ctx.hidVersionNumber = 0;
        ctx.hasHIDVersionNumber = NO;
        ctx.hidProductName = nil;
        ctx.hidManufacturerName = nil;
        ctx.hidDeclaresPrivilegedInput = NO;
        ctx.lastUsage = nil;
        if (ctx.peripheral == nil) {
            [orphanedUUIDs addObject:uuidKey];
        } else {
            [self recomputeProfileForContext:ctx];
        }
    }
    [self.remoteContextsByUUID removeObjectsForKeys:orphanedUUIDs];
    if (self.activePeripheralUUID.length > 0 && self.remoteContextsByUUID[self.activePeripheralUUID] == nil) {
        KKRemotePeripheralContext *replacement = self.remoteContextsByUUID.allValues.firstObject;
        if (replacement) {
            [self activateContext:replacement];
        } else {
            self.activePeripheralUUID = nil;
            [self applyActiveHIDMetadataFromDictionary:nil];
        }
    } else if (self.remoteContextsByUUID.count == 0) {
        [self applyActiveHIDMetadataFromDictionary:nil];
    }
    self.lastUsage = nil;
    Emit(@"hid_disabled", @{});
}

- (BOOL)refreshHIDDevicePresence {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self && !self.hidManager) {
        return self.hidDevicePresent;
    }
#endif
    if (!self.hidManager) {
        self.hidDevicePresent = NO;
        return NO;
    }
    self.hidDevicePresent = (self.matchedHIDDevices.count > 0);
    return self.hidDevicePresent;
}

- (void)releasePeripheralForSystemPairingIfNeeded {
    if (self.central.isScanning) {
        [self.central stopScan];
    }
    NSArray<KKRemotePeripheralContext *> *contexts = [self.remoteContextsByUUID.allValues copy];
    if (contexts.count > 0) {
        NSMutableArray<KKRemotePeripheralContext *> *hidContexts = [NSMutableArray array];
        for (KKRemotePeripheralContext *ctx in contexts) {
            if (ctx.hadHIDDevice || ctx.hidDeviceKeys.count > 0) {
                [hidContexts addObject:ctx];
            }
        }
        if (hidContexts.count == 0) {
            return;
        }
        BOOL activeReleased = NO;
        for (KKRemotePeripheralContext *ctx in hidContexts) {
            NSString *uuidKey = ctx.uuidKey;
            if (self.capturingPeripheralUUID.length > 0 && [self.capturingPeripheralUUID isEqualToString:uuidKey]) {
                ATVVCaptureGate gate = self.captureGate;
                ATVVCaptureDisable(&gate);
                self.captureGate = gate;
                self.keepCaptureOpen = NO;
                [self cancelMicrophoneOpenTimers];
                [self.keepAliveTimer invalidate];
                self.keepAliveTimer = nil;
                self.capturingPeripheralUUID = nil;
            }
            if (self.probePeripheralUUID.length > 0 && [self.probePeripheralUUID isEqualToString:uuidKey]) {
                ATVVCaptureGate gate = self.captureGate;
                if (gate.probing && !gate.authorized) {
                    ATVVCaptureDisable(&gate);
                    self.captureGate = gate;
                }
                self.probePeripheralUUID = nil;
            }
            if ([self.activePeripheralUUID isEqualToString:uuidKey]) {
                activeReleased = YES;
                self.activePeripheralUUID = nil;
            }
            CBPeripheral *current = ctx.peripheral;
            [ctx resetBLEAndATVVState];
            ctx.peripheral = nil;
            ctx.hadHIDDevice = NO;
            [self.remoteContextsByUUID removeObjectForKey:uuidKey];
            if (current) {
                [self.central cancelPeripheralConnection:current];
                Emit(@"ble_disconnected", @{@"message": @"", @"peripheralUuid": uuidKey});
            }
        }
        if (activeReleased) {
            [self promoteFallbackActiveContextExcluding:nil];
        }
        return;
    }
    if (self.peripheral) {
        CBPeripheral *current = self.peripheral;
        [self resetATVVState];
        self.peripheral = nil;
        [self.central cancelPeripheralConnection:current];
        Emit(@"ble_disconnected", @{@"message": @""});
    }
}

- (void)emitButtonDownAndTriggerDiscoveryForCanonicalCode:(uint8_t)canonicalCode peripheralUUID:(NSString *)peripheralUUID {
    NSString *buttonID = [NSString stringWithFormat:@"%02X", canonicalCode];
    NSString *uuidKey = NormalizedUUIDString(peripheralUUID);
    KKRemotePeripheralContext *ctx = uuidKey.length > 0 ? self.remoteContextsByUUID[uuidKey] : nil;

    NSString *prevUsage = ctx ? ctx.lastUsage : self.lastUsage;
    if ([prevUsage isEqualToString:buttonID]) return;
    if (prevUsage) {
        NSMutableDictionary *upPayload = [@{@"buttonId": prevUsage, @"source": @"hid"} mutableCopy];
        if (uuidKey.length > 0) upPayload[@"peripheralUuid"] = uuidKey;
        Emit(@"button_up", upPayload);
    }
    if (ctx) {
        ctx.lastUsage = buttonID;
        if (!self.keepCaptureOpen) {
            [self activateContext:ctx];
        }
    } else {
        self.lastUsage = buttonID;
    }
    NSMutableDictionary *downPayload = [@{@"buttonId": buttonID, @"source": @"hid"} mutableCopy];
    if (uuidKey.length > 0) downPayload[@"peripheralUuid"] = uuidKey;
    Emit(@"button_down", downPayload);

    if (!self.stopped && [self isBluetoothPoweredOn]) {
        if (ctx) {
            if (!ctx.peripheral) {
                [self pollOrScanForRemote];
                if (!ctx.peripheral) {
                    [self startDiscoveryWindowWithDuration:15.0];
                }
            } else if (ctx.peripheral.state == CBPeripheralStateDisconnected && !ctx.connectAttemptPending) {
                CBPeripheral *disconnectedPeripheral = ctx.peripheral;
                ctx.peripheral = nil;
                [ctx resetBLEAndATVVState];
                [self connectPeripheral:disconnectedPeripheral];
            }
        } else if (!self.peripheral) {
            [self startDiscoveryWindowWithDuration:15.0];
        } else if (self.peripheral.state == CBPeripheralStateDisconnected && !self.connectAttemptPending) {
            CBPeripheral *disconnectedPeripheral = self.peripheral;
            self.peripheral = nil;
            [self resetATVVState];
            [self connectPeripheral:disconnectedPeripheral];
        }
    }
}

- (void)handleReportID:(uint32_t)reportID data:(NSData *)data {
    [self handleReportID:reportID data:data device:NULL];
}

- (void)handleReportID:(uint32_t)reportID data:(NSData *)data device:(IOHIDDeviceRef)device {
    if (self.hidManager && device && ![self.matchedHIDDevices containsObject:[NSValue valueWithPointer:device]]) {
        return;
    }
    NSString *uuidKey = device
        ? NormalizedUUIDString(self.matchedHIDMetadataByDevice[[NSValue valueWithPointer:device]][@"peripheralUuid"])
        : nil;
    KKRemotePeripheralContext *ctx = uuidKey.length > 0 ? self.remoteContextsByUUID[uuidKey] : nil;

    self.hidDevicePresent = YES;
    if (ctx) {
        if (!ctx.peripheral && !ctx.connectAttemptPending && !self.stopped && [self isBluetoothPoweredOn]) {
            [self pollOrScanForRemote];
            if (!ctx.peripheral && !self.discoveryTimer) {
                [self startDiscoveryWindowWithDuration:15.0];
            }
        }
    } else if (!self.peripheral && !self.connectAttemptPending && !self.discoveryTimer && !self.stopped && [self isBluetoothPoweredOn]) {
        [self startDiscoveryWindowWithDuration:15.0];
    }
    if (data.length == 0) return;
    KKGoogleHIDButtonEvent event = KKGoogleDecodeHIDReport(reportID, data.bytes, data.length);
    if (!event.handled) return;
    if (event.canonicalButton == 0) {
        NSString *prevUsage = ctx ? ctx.lastUsage : self.lastUsage;
        if (prevUsage) {
            NSMutableDictionary *upPayload = [@{@"buttonId": prevUsage, @"source": @"hid"} mutableCopy];
            if (uuidKey.length > 0) upPayload[@"peripheralUuid"] = uuidKey;
            Emit(@"button_up", upPayload);
            if (ctx) ctx.lastUsage = nil;
            else self.lastUsage = nil;
        }
        return;
    }
    [self emitButtonDownAndTriggerDiscoveryForCanonicalCode:event.canonicalButton peripheralUUID:uuidKey];
}

- (void)handleHIDUsagePage:(uint32_t)usagePage usage:(uint32_t)usage value:(CFIndex)value {
    [self handleHIDUsagePage:usagePage usage:usage value:value device:NULL];
}

- (void)handleHIDUsagePage:(uint32_t)usagePage usage:(uint32_t)usage value:(CFIndex)value device:(IOHIDDeviceRef)device {
    if (self.hidManager && device && ![self.matchedHIDDevices containsObject:[NSValue valueWithPointer:device]]) {
        return;
    }
    if (usage > 0xFFFFU) return;
    uint8_t canonical = KKGoogleCanonicalButtonForHIDUsage(usagePage, (uint16_t)usage);
    if (canonical == 0) return;
    NSString *uuidKey = device
        ? NormalizedUUIDString(self.matchedHIDMetadataByDevice[[NSValue valueWithPointer:device]][@"peripheralUuid"])
        : nil;
    KKRemotePeripheralContext *ctx = uuidKey.length > 0 ? self.remoteContextsByUUID[uuidKey] : nil;

    self.hidDevicePresent = YES;
    if (ctx) {
        if (!ctx.peripheral && !ctx.connectAttemptPending && !self.stopped && [self isBluetoothPoweredOn]) {
            [self pollOrScanForRemote];
            if (!ctx.peripheral && !self.discoveryTimer) {
                [self startDiscoveryWindowWithDuration:15.0];
            }
        }
    } else if (!self.peripheral && !self.connectAttemptPending && !self.discoveryTimer && !self.stopped && [self isBluetoothPoweredOn]) {
        [self startDiscoveryWindowWithDuration:15.0];
    }
    if (value != 0) {
        [self emitButtonDownAndTriggerDiscoveryForCanonicalCode:canonical peripheralUUID:uuidKey];
        return;
    }
    NSString *buttonID = [NSString stringWithFormat:@"%02X", canonical];
    NSString *prevUsage = ctx ? ctx.lastUsage : self.lastUsage;
    if ([prevUsage isEqualToString:buttonID]) {
        NSMutableDictionary *upPayload = [@{@"buttonId": prevUsage, @"source": @"hid"} mutableCopy];
        if (uuidKey.length > 0) upPayload[@"peripheralUuid"] = uuidKey;
        Emit(@"button_up", upPayload);
        if (ctx) ctx.lastUsage = nil;
        else self.lastUsage = nil;
    }
}

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    switch (central.state) {
        case CBManagerStatePoweredOn:
            Emit(@"bluetooth_ready", @{});
            [self discoverRemote];
            break;
        case CBManagerStateUnauthorized:
            Emit(@"permission_required", @{@"permission": @"bluetooth"});
            break;
        case CBManagerStatePoweredOff: {
            [self stopDiscoveryTimer];
            self.scanningEmitted = NO;
            [central stopScan];
            [self cancelMicrophoneOpenTimers];
            [self.keepAliveTimer invalidate];
            self.keepAliveTimer = nil;
            self.keepCaptureOpen = NO;
            self.capturingPeripheralUUID = nil;
            NSMutableArray<NSString *> *toRemove = [NSMutableArray array];
            for (NSString *uuidKey in self.remoteContextsByUUID) {
                KKRemotePeripheralContext *ctx = self.remoteContextsByUUID[uuidKey];
                [ctx resetBLEAndATVVState];
                ctx.peripheral = nil;
                if (ctx.hidDeviceKeys.count == 0) {
                    [toRemove addObject:uuidKey];
                }
            }
            [self.remoteContextsByUUID removeObjectsForKeys:toRemove];
            if (self.activePeripheralUUID.length > 0 && self.remoteContextsByUUID[self.activePeripheralUUID] == nil) {
                self.activePeripheralUUID = nil;
            }
            [self resetATVVState];
            self.peripheral = nil;
            Emit(@"bluetooth_off", @{});
            break;
        }
        case CBManagerStateUnsupported:
            Emit(@"unsupported_platform", @{});
            break;
        default:
            break;
    }
}

- (BOOL)discoveryShouldStop {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self && !self.central) {
        return self.peripheral != nil;
    }
#endif
    return [self hasAnyConnectedOrConnectingPeripheral] && ![self hasUnconnectedMatchedHIDRemote];
}

- (void)startDiscoveryTimer {
    if (self.stopped || ![self isBluetoothPoweredOn] || [self discoveryShouldStop]) {
        [self stopDiscoveryTimer];
        return;
    }
    if (self.discoveryTimer) return;
    __weak RemoteHelper *weakSelf = self;
    self.discoveryTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *timer) {
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped || ![helper isBluetoothPoweredOn] || [helper discoveryShouldStop]) {
            [helper stopDiscoveryTimer];
            return;
        }
        [helper pollOrScanForRemote];
    }];
}

- (void)stopDiscoveryTimer {
    [self.discoveryTimer invalidate];
    self.discoveryTimer = nil;
    [self.discoveryWindowTimer invalidate];
    self.discoveryWindowTimer = nil;
}

- (NSUserDefaults *)preferencesStore {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self && self.testUserDefaults) {
        return self.testUserDefaults;
    }
#endif
    return [NSUserDefaults standardUserDefaults];
}

- (BOOL)isRememberedATVVPeripheral:(CBPeripheral *)peripheral {
    NSString *uuidKey = NormalizedUUIDString(peripheral.identifier.UUIDString);
    if (uuidKey.length == 0) return NO;
    NSUserDefaults *defaults = [self preferencesStore];
    NSArray *verifiedList = [defaults arrayForKey:kKnownChromecastPeripheralATVVVerifiedUUIDsKey];
    if ([verifiedList isKindOfClass:[NSArray class]]) {
        for (id entry in verifiedList) {
            NSString *norm = NormalizedUUIDString(entry);
            if (norm.length > 0 && [norm isEqualToString:uuidKey]) {
                return YES;
            }
        }
    }
    NSString *verifiedUUIDString = NormalizedUUIDString([defaults stringForKey:kLastChromecastPeripheralATVVVerifiedUUIDKey]);
    return verifiedUUIDString.length > 0 && [verifiedUUIDString isEqualToString:uuidKey];
}

- (NSArray<CBPeripheral *> *)retrieveKnownChromecastPeripherals {
    if (!self.central) return @[];
    NSMutableOrderedSet<NSString *> *uuidStrings = [NSMutableOrderedSet orderedSet];
    NSMutableSet<NSString *> *hidUUIDStrings = [NSMutableSet set];
    for (NSDictionary *meta in self.matchedHIDMetadataByDevice.allValues) {
        NSString *norm = NormalizedUUIDString(meta[@"peripheralUuid"]);
        if (norm.length > 0) {
            [uuidStrings addObject:norm];
            [hidUUIDStrings addObject:norm];
        }
    }
    NSUserDefaults *defaults = [self preferencesStore];
    NSArray *savedList = [defaults arrayForKey:kKnownChromecastPeripheralUUIDsKey];
    if ([savedList isKindOfClass:[NSArray class]]) {
        for (id entry in savedList) {
            NSString *norm = NormalizedUUIDString(entry);
            if (norm.length > 0) [uuidStrings addObject:norm];
        }
    }
    NSString *legacyLast = NormalizedUUIDString([defaults stringForKey:kLastChromecastPeripheralUUIDKey]);
    if (legacyLast.length > 0) [uuidStrings addObject:legacyLast];

    if (uuidStrings.count == 0) return @[];
    NSMutableArray<NSUUID *> *nsUUIDs = [NSMutableArray arrayWithCapacity:uuidStrings.count];
    for (NSString *s in uuidStrings) {
        NSUUID *parsed = [[NSUUID alloc] initWithUUIDString:s];
        if (parsed) [nsUUIDs addObject:parsed];
    }
    if (nsUUIDs.count == 0) return @[];

    NSArray<CBPeripheral *> *peripherals = [self.central retrievePeripheralsWithIdentifiers:nsUUIDs];
    BOOL hidPresent = [self refreshHIDDevicePresence];
    NSMutableArray<CBPeripheral *> *matched = [NSMutableArray array];
    for (CBPeripheral *candidate in peripherals) {
        if ([self isExcludedRemoteName:candidate.name]) continue;
        NSString *candidateUUID = NormalizedUUIDString(candidate.identifier.UUIDString);
        if ([self isChromecastRemote:candidate] ||
            [self isRememberedATVVPeripheral:candidate] ||
            (candidateUUID.length > 0 && [hidUUIDStrings containsObject:candidateUUID]) ||
            (candidate.name.length == 0 && hidPresent)) {
            [matched addObject:candidate];
        }
    }
    return [matched copy];
}

- (CBPeripheral *)retrieveKnownChromecastPeripheral {
    return [self retrieveKnownChromecastPeripherals].firstObject;
}

- (void)rememberChromecastPeripheral:(CBPeripheral *)peripheral atvvVerified:(BOOL)atvvVerified {
    NSString *uuidKey = NormalizedUUIDString(peripheral.identifier.UUIDString);
    if (uuidKey.length == 0) return;
    NSUserDefaults *defaults = [self preferencesStore];
    [defaults setObject:uuidKey forKey:kLastChromecastPeripheralUUIDKey];

    NSMutableArray<NSString *> *known = [NSMutableArray array];
    [known addObject:uuidKey];
    NSArray *existing = [defaults arrayForKey:kKnownChromecastPeripheralUUIDsKey];
    if ([existing isKindOfClass:[NSArray class]]) {
        for (id entry in existing) {
            NSString *norm = NormalizedUUIDString(entry);
            if (norm.length > 0 && ![known containsObject:norm] && known.count < 8) {
                [known addObject:norm];
            }
        }
    }
    [defaults setObject:[known copy] forKey:kKnownChromecastPeripheralUUIDsKey];

    if (atvvVerified) {
        [defaults setObject:uuidKey forKey:kLastChromecastPeripheralATVVVerifiedUUIDKey];
        NSMutableArray<NSString *> *verified = [NSMutableArray array];
        [verified addObject:uuidKey];
        NSArray *existingVerified = [defaults arrayForKey:kKnownChromecastPeripheralATVVVerifiedUUIDsKey];
        if ([existingVerified isKindOfClass:[NSArray class]]) {
            for (id entry in existingVerified) {
                NSString *norm = NormalizedUUIDString(entry);
                if (norm.length > 0 && ![verified containsObject:norm] && verified.count < 8) {
                    [verified addObject:norm];
                }
            }
        }
        [defaults setObject:[verified copy] forKey:kKnownChromecastPeripheralATVVVerifiedUUIDsKey];
    }
    [defaults synchronize];
}

- (void)forgetChromecastPeripheral:(CBPeripheral *)peripheral {
    NSString *uuidKey = NormalizedUUIDString(peripheral.identifier.UUIDString);
    if (uuidKey.length == 0) return;
    NSUserDefaults *defaults = [self preferencesStore];

    NSMutableArray<NSString *> *known = [NSMutableArray array];
    NSArray *existing = [defaults arrayForKey:kKnownChromecastPeripheralUUIDsKey];
    if ([existing isKindOfClass:[NSArray class]]) {
        for (id entry in existing) {
            NSString *norm = NormalizedUUIDString(entry);
            if (norm.length > 0 && ![norm isEqualToString:uuidKey] && ![known containsObject:norm]) {
                [known addObject:norm];
            }
        }
    }
    if (known.count > 0) {
        [defaults setObject:[known copy] forKey:kKnownChromecastPeripheralUUIDsKey];
    } else {
        [defaults removeObjectForKey:kKnownChromecastPeripheralUUIDsKey];
    }

    NSString *savedUUIDString = NormalizedUUIDString([defaults stringForKey:kLastChromecastPeripheralUUIDKey]);
    if (savedUUIDString.length > 0 && [savedUUIDString isEqualToString:uuidKey]) {
        [defaults removeObjectForKey:kLastChromecastPeripheralUUIDKey];
    }

    NSMutableArray<NSString *> *verified = [NSMutableArray array];
    NSArray *existingVerified = [defaults arrayForKey:kKnownChromecastPeripheralATVVVerifiedUUIDsKey];
    if ([existingVerified isKindOfClass:[NSArray class]]) {
        for (id entry in existingVerified) {
            NSString *norm = NormalizedUUIDString(entry);
            if (norm.length > 0 && ![norm isEqualToString:uuidKey] && ![verified containsObject:norm]) {
                [verified addObject:norm];
            }
        }
    }
    if (verified.count > 0) {
        [defaults setObject:[verified copy] forKey:kKnownChromecastPeripheralATVVVerifiedUUIDsKey];
    } else {
        [defaults removeObjectForKey:kKnownChromecastPeripheralATVVVerifiedUUIDsKey];
    }

    NSString *verifiedUUIDString = NormalizedUUIDString([defaults stringForKey:kLastChromecastPeripheralATVVVerifiedUUIDKey]);
    if (verifiedUUIDString.length > 0 && [verifiedUUIDString isEqualToString:uuidKey]) {
        [defaults removeObjectForKey:kLastChromecastPeripheralATVVVerifiedUUIDKey];
    }
    [defaults synchronize];
}

- (void)discoverRemote {
    NSUserDefaults *defaults = [self preferencesStore];
    NSString *savedUUID = [defaults stringForKey:kLastChromecastPeripheralUUIDKey];
    NSArray *knownList = [defaults arrayForKey:kKnownChromecastPeripheralUUIDsKey];
    BOOL hasKnown = savedUUID.length > 0 || ([knownList isKindOfClass:[NSArray class]] && knownList.count > 0);
    NSTimeInterval initialDuration = hasKnown ? 15.0 : 60.0;
    [self startDiscoveryWindowWithDuration:initialDuration];
}

- (void)startDiscoveryWindowWithDuration:(NSTimeInterval)duration {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self) {
        if (duration <= 0) duration = 15.0;
        self.testDiscoveryWindowStartCount++;
        self.testLastDiscoveryWindowDuration = duration;
        if (!self.central) {
            if (self.stopped || !self.testBluetoothPoweredOn || self.peripheral) {
                [self stopDiscoveryTimer];
                return;
            }
            if (!self.discoveryTimer) {
                self.discoveryTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *timer) {}];
            }
            return;
        }
    }
#endif
    if (self.stopped || ![self isBluetoothPoweredOn] || [self discoveryShouldStop]) {
        [self stopDiscoveryTimer];
        return;
    }
    if (duration <= 0) duration = 15.0;
    [self pollOrScanForRemote];
    if ([self discoveryShouldStop]) return;

    [self startDiscoveryTimer];
    [self.discoveryWindowTimer invalidate];
    __weak RemoteHelper *weakSelf = self;
    self.discoveryWindowTimer = [NSTimer scheduledTimerWithTimeInterval:duration repeats:NO block:^(NSTimer *timer) {
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) return;
        [helper stopDiscoveryTimer];
        if (helper.central.isScanning) [helper.central stopScan];
        helper.scanningEmitted = NO;
        if (![helper hasAnyConnectedPeripheral]) {
            Emit(@"remote_standby", @{});
        }
    }];
}

- (void)pollOrScanForRemote {
    if (self.stopped || ![self isBluetoothPoweredOn]) return;
    if (!self.central) return;
    [self refreshHIDDevicePresence];
    CBUUID *atvvService = [CBUUID UUIDWithString:ATVVServiceUUID];
    CBUUID *hidService = [CBUUID UUIDWithString:@"1812"];

    NSMutableSet<NSString *> *hidUUIDs = [NSMutableSet set];
    for (NSDictionary *meta in self.matchedHIDMetadataByDevice.allValues) {
        NSString *norm = NormalizedUUIDString(meta[@"peripheralUuid"]);
        if (norm.length > 0) [hidUUIDs addObject:norm];
    }

    NSMutableOrderedSet<NSString *> *queuedUUIDs = [NSMutableOrderedSet orderedSet];
    NSMutableArray<CBPeripheral *> *candidates = [NSMutableArray array];
    NSMutableSet<NSString *> *atvvMatchedUUIDs = [NSMutableSet set];

    void (^enqueueIfEligible)(CBPeripheral *, BOOL) = ^(CBPeripheral *candidate, BOOL viaATVV) {
        if (!candidate) return;
        if ([self isExcludedRemoteName:candidate.name]) return;
        NSString *uuidKey = NormalizedUUIDString(candidate.identifier.UUIDString);
        if (uuidKey.length == 0 || [queuedUUIDs containsObject:uuidKey]) return;
        KKRemotePeripheralContext *existing = self.remoteContextsByUUID[uuidKey];
        if (existing && existing.peripheral &&
            (existing.peripheral.state == CBPeripheralStateConnected || existing.connectAttemptPending)) {
            return;
        }
        [queuedUUIDs addObject:uuidKey];
        [candidates addObject:candidate];
        if (viaATVV) [atvvMatchedUUIDs addObject:uuidKey];
    };

    NSArray<CBPeripheral *> *atvvConnected = [self.central retrieveConnectedPeripheralsWithServices:@[atvvService]];
    for (CBPeripheral *candidate in atvvConnected) {
        enqueueIfEligible(candidate, YES);
    }

    for (CBPeripheral *candidate in candidates) {
        NSString *uuidKey = NormalizedUUIDString(candidate.identifier.UUIDString);
        BOOL viaATVV = (uuidKey.length > 0 && [atvvMatchedUUIDs containsObject:uuidKey]);
        [self connectPeripheral:candidate matchedViaATVV:viaATVV];
    }

    if ([self discoveryShouldStop]) {
        [self stopDiscoveryTimer];
        if (self.central.isScanning) [self.central stopScan];
        self.scanningEmitted = NO;
        return;
    }

    [candidates removeAllObjects];

    NSArray<CBUUID *> *queryServices = @[
        atvvService,
        hidService,
        [CBUUID UUIDWithString:@"180A"],
        [CBUUID UUIDWithString:@"180F"],
        [CBUUID UUIDWithString:@"1800"]
    ];
    NSArray<CBPeripheral *> *connected = [self.central retrieveConnectedPeripheralsWithServices:queryServices];
    for (CBPeripheral *candidate in connected) {
        NSString *uuidKey = NormalizedUUIDString(candidate.identifier.UUIDString);
        if ([self isChromecastRemote:candidate] ||
            (uuidKey.length > 0 && [hidUUIDs containsObject:uuidKey])) {
            enqueueIfEligible(candidate, [self isRememberedATVVPeripheral:candidate]);
        }
    }

    for (CBPeripheral *known in [self retrieveKnownChromecastPeripherals]) {
        enqueueIfEligible(known, [self isRememberedATVVPeripheral:known]);
    }

    for (CBPeripheral *candidate in candidates) {
        NSString *uuidKey = NormalizedUUIDString(candidate.identifier.UUIDString);
        BOOL viaATVV = (uuidKey.length > 0 && [atvvMatchedUUIDs containsObject:uuidKey]);
        [self connectPeripheral:candidate matchedViaATVV:viaATVV];
    }

    if ([self discoveryShouldStop]) {
        [self stopDiscoveryTimer];
        if (self.central.isScanning) [self.central stopScan];
        self.scanningEmitted = NO;
        return;
    }

    if (!self.central.isScanning) {
        [self.central scanForPeripheralsWithServices:@[atvvService, hidService]
                                             options:@{CBCentralManagerScanOptionAllowDuplicatesKey: @NO}];
    }
    if (![self hasAnyConnectedPeripheral] && !self.scanningEmitted) {
        self.scanningEmitted = YES;
        Emit(@"scanning", @{});
    }
}

- (BOOL)isExcludedRemoteName:(NSString *)name {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    return KKGoogleNameIsExcludedNonGoogleRemote(name.UTF8String) ? YES : NO;
}

- (BOOL)matchesKnownRemoteName:(NSString *)name {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    return KKGoogleMatchModelFamilyByName(name.UTF8String) != KKGoogleModelFamilyUnknown;
}

- (BOOL)isChromecastRemote:(CBPeripheral *)peripheral {
    return [self matchesKnownRemoteName:peripheral.name];
}

- (BOOL)advertisementDataContainsATVVService:(NSDictionary<NSString *, id> *)advertisementData {
    if (![advertisementData isKindOfClass:[NSDictionary class]]) return NO;
    CBUUID *atvvService = [CBUUID UUIDWithString:ATVVServiceUUID];
    NSArray<NSString *> *keys = @[
        CBAdvertisementDataServiceUUIDsKey,
        CBAdvertisementDataOverflowServiceUUIDsKey
    ];
    for (NSString *key in keys) {
        id value = advertisementData[key];
        if (![value isKindOfClass:[NSArray class]]) continue;
        for (id entry in (NSArray *)value) {
            if ([entry isKindOfClass:[CBUUID class]] && [(CBUUID *)entry isEqual:atvvService]) {
                return YES;
            }
        }
    }
    return NO;
}

- (void)emitEvent:(NSString *)type fields:(NSDictionary *)fields withPeripheralUUID:(NSString *)uuidKey {
    if (uuidKey.length == 0) {
        Emit(type, fields);
        return;
    }
    NSMutableDictionary *mutable = fields ? [fields mutableCopy] : [NSMutableDictionary dictionary];
    mutable[@"peripheralUuid"] = uuidKey;
    Emit(type, [mutable copy]);
}

- (void)promoteFallbackActiveContextExcluding:(NSString *)excludedUUID {
    KKRemotePeripheralContext *readyConnected = nil;
    KKRemotePeripheralContext *anyConnected = nil;
    KKRemotePeripheralContext *anyHID = nil;
    for (KKRemotePeripheralContext *candidate in self.remoteContextsByUUID.allValues) {
        if (excludedUUID.length > 0 && [candidate.uuidKey isEqualToString:excludedUUID]) continue;
        if (candidate.peripheral && candidate.peripheral.state == CBPeripheralStateConnected) {
            if ([candidate isATVVReady] && !readyConnected) readyConnected = candidate;
            if (!anyConnected) anyConnected = candidate;
        } else if (candidate.hidDeviceKeys.count > 0 && !anyHID) {
            anyHID = candidate;
        }
    }
    KKRemotePeripheralContext *replacement = readyConnected ?: (anyConnected ?: anyHID);
    if (replacement) {
        [self activateContext:replacement];
    } else {
        self.activePeripheralUUID = nil;
        self.peripheral = nil;
        [self resetATVVState];
    }
}

- (void)centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary<NSString *,id> *)advertisementData RSSI:(NSNumber *)RSSI {
    if (self.stopped || !peripheral) return;
    NSString *uuidKey = NormalizedUUIDString(peripheral.identifier.UUIDString);
    if (uuidKey.length > 0) {
        KKRemotePeripheralContext *existing = self.remoteContextsByUUID[uuidKey];
        if (existing && existing.peripheral &&
            (existing.peripheral.state == CBPeripheralStateConnected || existing.connectAttemptPending)) {
            return;
        }
    }
    NSString *advertisedName = [advertisementData[CBAdvertisementDataLocalNameKey] isKindOfClass:[NSString class]]
        ? advertisementData[CBAdvertisementDataLocalNameKey] : @"";
    if ([self isExcludedRemoteName:peripheral.name] || [self isExcludedRemoteName:advertisedName]) {
        return;
    }
    BOOL matchesName = [self isChromecastRemote:peripheral] ||
        [self matchesKnownRemoteName:advertisedName];
    BOOL advertisesATVV = [self advertisementDataContainsATVVService:advertisementData];
    if (!matchesName && !advertisesATVV) return;
    [self connectPeripheral:peripheral matchedViaATVV:advertisesATVV];
    if ([self discoveryShouldStop]) {
        [self stopDiscoveryTimer];
        self.scanningEmitted = NO;
        [central stopScan];
    }
}

- (void)resetATVVState {
    ATVVCaptureGate gate = self.captureGate;
    ATVVCaptureDisable(&gate);
    self.captureGate = gate;
    self.keepCaptureOpen = NO;
    [self cancelMicrophoneOpenTimers];
    [self.keepAliveTimer invalidate];
    self.keepAliveTimer = nil;
    self.probePeripheralUUID = nil;
    self.connectAttemptPending = NO;
    self.capabilityRequestOutstanding = NO;
    self.audioNotificationReady = NO;
    self.controlNotificationReady = NO;
    self.commandCharacteristic = nil;
    self.audioCharacteristic = nil;
    self.controlCharacteristic = nil;
    self.batteryCharacteristic = nil;
    self.disManufacturerName = nil;
    self.disModelNumber = nil;
    self.disFirmwareRevision = nil;
    self.disHardwareRevision = nil;
    self.disVendorID = 0;
    self.disProductID = 0;
    self.disHIDVersion = 0;
    self.hasDISPnPID = NO;
    self.capsVersion = 0;
    self.codec = 0;
    self.frameSize = 0;
    self.streamID = 0;
    self.sequence = 0;
    self.predictor = 0;
    self.stepIndex = 0;
    self.isStreaming = NO;
    self.voiceButtonPressed = NO;
    self.remappedATVVVoiceDown = NO;
    self.audioFrameCount = 0;
    self.emittedAudioFrameCount = 0;
    self.lastAudioStopUptime = 0;
    self.lastAudioFrameUptime = 0;
    self.lastVoicePressUptime = 0;
    self.pendingMicrophoneOpen = NO;
    self.hasPendingSyncBeforeStart = NO;
    self.previous8kSample = nil;
    self.peripheralMatchedViaATVV = NO;
    self.remoteUsesDelayedHostOpenATVV = NO;
    self.hasSilent60sCutoffQuirk = NO;
    self.delayedHostOpenAwaitingAudio = NO;
    self.delayedHostOpenPendingCheck = NO;
#ifdef KKMIC_HELPER_TESTING
    self.testATVVReady = NO;
#endif
}

- (void)connectPeripheral:(CBPeripheral *)peripheral {
    [self connectPeripheral:peripheral matchedViaATVV:NO];
}

- (void)connectPeripheral:(CBPeripheral *)peripheral matchedViaATVV:(BOOL)matchedViaATVV {
    if (!peripheral) return;
    if ([self isExcludedRemoteName:peripheral.name]) return;
    NSString *uuidKey = NormalizedUUIDString(peripheral.identifier.UUIDString);
    if (uuidKey.length == 0) return;

    KKRemotePeripheralContext *ctx = [self ensureContextForUUID:uuidKey];
    if (ctx.peripheral == peripheral &&
        (peripheral.state == CBPeripheralStateConnected || ctx.connectAttemptPending)) {
        return;
    }
    if (ctx.peripheral && ctx.peripheral != peripheral) {
        [self.central cancelPeripheralConnection:ctx.peripheral];
    }
    [ctx resetBLEAndATVVState];
    ctx.peripheral = peripheral;
    ctx.matchedViaATVV = matchedViaATVV;
    peripheral.delegate = self;

    if (self.activePeripheralUUID.length == 0 || [self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
        self.activePeripheralUUID = nil;
        [self activateContext:ctx];
    }

    NSString *displayName = peripheral.name.length > 0 ? peripheral.name : @"Chromecast Voice Remote";
    if (peripheral.state == CBPeripheralStateConnected) {
        ctx.connectAttemptPending = NO;
        ctx.connectAttemptGeneration++;
        [self rememberChromecastPeripheral:peripheral atvvVerified:ctx.matchedViaATVV];
        Emit(@"ble_connected", @{@"name": displayName, @"peripheralUuid": ctx.uuidKey});
        if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
            [self activateContext:ctx];
        }
        if ([self discoveryShouldStop]) {
            [self stopDiscoveryTimer];
            if (self.central.isScanning) [self.central stopScan];
            self.scanningEmitted = NO;
        }
        [peripheral discoverServices:@[
            [CBUUID UUIDWithString:ATVVServiceUUID],
            [CBUUID UUIDWithString:BatteryServiceUUID],
            [CBUUID UUIDWithString:DeviceInfoServiceUUID]
        ]];
        return;
    }
    ctx.connectAttemptPending = YES;
    NSUInteger generation = ++ctx.connectAttemptGeneration;
    [self.central connectPeripheral:peripheral options:nil];
    if (![self hasAnyConnectedPeripheral]) {
        Emit(@"connecting", @{@"name": displayName, @"peripheralUuid": ctx.uuidKey});
    }
    __weak RemoteHelper *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) return;
        KKRemotePeripheralContext *currentCtx = helper.remoteContextsByUUID[uuidKey];
        if (!currentCtx || !currentCtx.connectAttemptPending ||
            currentCtx.connectAttemptGeneration != generation || currentCtx.peripheral != peripheral) return;
        currentCtx.connectAttemptPending = NO;
        Emit(@"device_error", @{@"message": @"Bluetooth connection timed out; retrying", @"peripheralUuid": uuidKey});
        [helper.central cancelPeripheralConnection:peripheral];
        if (helper.probePeripheralUUID.length > 0 && [helper.probePeripheralUUID isEqualToString:uuidKey]) {
            ATVVCaptureGate gate = helper.captureGate;
            if (gate.probing && !gate.authorized) {
                ATVVCaptureDisable(&gate);
                helper.captureGate = gate;
            }
            helper.probePeripheralUUID = nil;
        }
        [currentCtx resetBLEAndATVVState];
        currentCtx.peripheral = nil;
        if (currentCtx.hidDeviceKeys.count == 0) {
            [helper.remoteContextsByUUID removeObjectForKey:uuidKey];
        }
        if ([helper.activePeripheralUUID isEqualToString:uuidKey]) {
            helper.activePeripheralUUID = nil;
            [helper promoteFallbackActiveContextExcluding:uuidKey];
        }
        [helper retryScan];
    });
}

- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral {
    KKRemotePeripheralContext *ctx = [self contextForPeripheral:peripheral];
    if (!ctx || self.stopped) return;
    ctx.connectAttemptPending = NO;
    ctx.connectAttemptGeneration++;
    [self rememberChromecastPeripheral:peripheral atvvVerified:ctx.matchedViaATVV];
    NSString *displayName = peripheral.name.length > 0 ? peripheral.name : @"Chromecast Voice Remote";
    Emit(@"ble_connected", @{@"name": displayName, @"peripheralUuid": ctx.uuidKey});
    KKRemotePeripheralContext *activeCtx = [self activeContext];
    if (!activeCtx || [activeCtx.uuidKey isEqualToString:ctx.uuidKey] ||
        !activeCtx.peripheral || activeCtx.peripheral.state != CBPeripheralStateConnected) {
        [self activateContext:ctx];
    }
    if ([self discoveryShouldStop]) {
        [self stopDiscoveryTimer];
        if (self.central.isScanning) [self.central stopScan];
        self.scanningEmitted = NO;
    }
    [peripheral discoverServices:@[
        [CBUUID UUIDWithString:ATVVServiceUUID],
        [CBUUID UUIDWithString:BatteryServiceUUID],
        [CBUUID UUIDWithString:DeviceInfoServiceUUID]
    ]];
}

- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)peripheral
                 error:(NSError *)error {
    KKRemotePeripheralContext *ctx = [self contextForPeripheral:peripheral];
    if (!ctx) return;
    NSString *uuidKey = ctx.uuidKey;
    if (self.probePeripheralUUID.length > 0 && [self.probePeripheralUUID isEqualToString:uuidKey]) {
        ATVVCaptureGate gate = self.captureGate;
        if (gate.probing && !gate.authorized) {
            ATVVCaptureDisable(&gate);
            self.captureGate = gate;
        }
        self.probePeripheralUUID = nil;
    }
    [ctx resetBLEAndATVVState];
    ctx.peripheral = nil;
    if (ctx.hidDeviceKeys.count == 0) {
        [self.remoteContextsByUUID removeObjectForKey:uuidKey];
    }
    if ([self.activePeripheralUUID isEqualToString:uuidKey]) {
        self.activePeripheralUUID = nil;
        [self promoteFallbackActiveContextExcluding:uuidKey];
    }
    Emit(@"device_error", @{
        @"message": error.localizedDescription ?: @"Bluetooth connection failed",
        @"peripheralUuid": uuidKey
    });
    [self retryScan];
}

- (void)centralManager:(CBCentralManager *)central didDisconnectPeripheral:(CBPeripheral *)peripheral
                 error:(NSError *)error {
    KKRemotePeripheralContext *ctx = [self contextForPeripheral:peripheral];
    if (!ctx) return;
    NSString *uuidKey = ctx.uuidKey;
    BOOL wasCapturing = (self.capturingPeripheralUUID.length > 0 &&
                         [self.capturingPeripheralUUID isEqualToString:uuidKey]);
    if (wasCapturing) {
        ATVVCaptureGate gate = self.captureGate;
        ATVVCaptureDisable(&gate);
        self.captureGate = gate;
        [self cancelMicrophoneOpenTimers];
        [self.keepAliveTimer invalidate];
        self.keepAliveTimer = nil;
        self.keepCaptureOpen = NO;
        self.capturingPeripheralUUID = nil;
    }
    if (self.probePeripheralUUID.length > 0 && [self.probePeripheralUUID isEqualToString:uuidKey]) {
        ATVVCaptureGate gate = self.captureGate;
        if (gate.probing && !gate.authorized) {
            ATVVCaptureDisable(&gate);
            self.captureGate = gate;
        }
        self.probePeripheralUUID = nil;
    }
    [ctx resetBLEAndATVVState];
    ctx.peripheral = nil;
    if (ctx.hidDeviceKeys.count == 0) {
        [self.remoteContextsByUUID removeObjectForKey:uuidKey];
    } else {
        [self recomputeProfileForContext:ctx];
    }
    if ([self.activePeripheralUUID isEqualToString:uuidKey]) {
        self.activePeripheralUUID = nil;
        [self promoteFallbackActiveContextExcluding:uuidKey];
    }
    Emit(@"ble_disconnected", @{
        @"message": error.localizedDescription ?: @"",
        @"peripheralUuid": uuidKey
    });
    if (!self.stopped) [self retryScan];
}

- (void)peripheral:(CBPeripheral *)peripheral didDiscoverServices:(NSError *)error {
    KKRemotePeripheralContext *ctx = [self contextForPeripheral:peripheral];
    if (!ctx) return;
    CBUUID *target = [CBUUID UUIDWithString:ATVVServiceUUID];
    CBUUID *batteryUUID = [CBUUID UUIDWithString:BatteryServiceUUID];
    CBUUID *disUUID = [CBUUID UUIDWithString:DeviceInfoServiceUUID];
    CBService *service = nil;
    CBService *batteryService = nil;
    CBService *disService = nil;
    for (CBService *candidate in peripheral.services) {
        if ([candidate.UUID isEqual:target]) { service = candidate; }
        else if ([candidate.UUID isEqual:batteryUUID]) { batteryService = candidate; }
        else if ([candidate.UUID isEqual:disUUID]) { disService = candidate; }
    }
    if (error || !service) {
        if (!error && !service) {
            [self forgetChromecastPeripheral:peripheral];
        }
        [self failContext:ctx message:error.localizedDescription ?: @"ATVV service was not found after connection"];
        return;
    }
    ctx.matchedViaATVV = YES;
    if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
        self.peripheralMatchedViaATVV = YES;
    }
    [self rememberChromecastPeripheral:peripheral atvvVerified:YES];
    [peripheral discoverCharacteristics:@[
        [CBUUID UUIDWithString:ATVVCommandUUID],
        [CBUUID UUIDWithString:ATVVAudioUUID],
        [CBUUID UUIDWithString:ATVVControlUUID]
    ] forService:service];
    if (batteryService) {
        [peripheral discoverCharacteristics:@[[CBUUID UUIDWithString:BatteryLevelUUID]] forService:batteryService];
    }
    if (disService) {
        [peripheral discoverCharacteristics:@[
            [CBUUID UUIDWithString:DISManufacturerNameUUID],
            [CBUUID UUIDWithString:DISModelNumberUUID],
            [CBUUID UUIDWithString:DISFirmwareRevisionUUID],
            [CBUUID UUIDWithString:DISHardwareRevisionUUID],
            [CBUUID UUIDWithString:DISPnPIDUUID]
        ] forService:disService];
    }
}

- (void)peripheral:(CBPeripheral *)peripheral didDiscoverCharacteristicsForService:(CBService *)service error:(NSError *)error {
    KKRemotePeripheralContext *ctx = [self contextForPeripheral:peripheral];
    if (!ctx) return;
    if ([service.UUID isEqual:[CBUUID UUIDWithString:BatteryServiceUUID]]) {
        if (error) return;
        for (CBCharacteristic *characteristic in service.characteristics) {
            if ([characteristic.UUID isEqual:[CBUUID UUIDWithString:BatteryLevelUUID]]) {
                ctx.batteryCharacteristic = characteristic;
                if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
                    self.batteryCharacteristic = characteristic;
                }
                [peripheral readValueForCharacteristic:characteristic];
                if (characteristic.properties & CBCharacteristicPropertyNotify) {
                    [peripheral setNotifyValue:YES forCharacteristic:characteristic];
                }
                break;
            }
        }
        return;
    }
    if ([service.UUID isEqual:[CBUUID UUIDWithString:DeviceInfoServiceUUID]]) {
        if (error) return;
        NSSet<CBUUID *> *wantedDIS = [NSSet setWithArray:@[
            [CBUUID UUIDWithString:DISManufacturerNameUUID],
            [CBUUID UUIDWithString:DISModelNumberUUID],
            [CBUUID UUIDWithString:DISFirmwareRevisionUUID],
            [CBUUID UUIDWithString:DISHardwareRevisionUUID],
            [CBUUID UUIDWithString:DISPnPIDUUID]
        ]];
        for (CBCharacteristic *characteristic in service.characteristics) {
            if ([wantedDIS containsObject:characteristic.UUID]) {
                [peripheral readValueForCharacteristic:characteristic];
            }
        }
        return;
    }
    if (error) {
        [self failContext:ctx message:error.localizedDescription ?: @"ATVV characteristic discovery failed"];
        return;
    }
    for (CBCharacteristic *characteristic in service.characteristics) {
        NSString *uuid = characteristic.UUID.UUIDString.uppercaseString;
        if ([uuid isEqualToString:ATVVCommandUUID]) {
            ctx.commandCharacteristic = characteristic;
            if (characteristic.properties & (CBCharacteristicPropertyNotify | CBCharacteristicPropertyIndicate)) {
                [peripheral setNotifyValue:YES forCharacteristic:characteristic];
            }
        } else if ([uuid isEqualToString:ATVVAudioUUID]) {
            ctx.audioCharacteristic = characteristic;
            [peripheral setNotifyValue:YES forCharacteristic:characteristic];
        } else if ([uuid isEqualToString:ATVVControlUUID]) {
            ctx.controlCharacteristic = characteristic;
            [peripheral setNotifyValue:YES forCharacteristic:characteristic];
        }
    }
    if (!ctx.commandCharacteristic || !ctx.audioCharacteristic || !ctx.controlCharacteristic) {
        [self failContext:ctx message:@"ATVV command/audio/control characteristics are incomplete"];
        return;
    }
    ctx.audioNotificationReady = ctx.audioCharacteristic.isNotifying;
    ctx.controlNotificationReady = ctx.controlCharacteristic.isNotifying;
    if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
        self.commandCharacteristic = ctx.commandCharacteristic;
        self.audioCharacteristic = ctx.audioCharacteristic;
        self.controlCharacteristic = ctx.controlCharacteristic;
        self.audioNotificationReady = ctx.audioNotificationReady;
        self.controlNotificationReady = ctx.controlNotificationReady;
    }
    NSString *uuidKey = ctx.uuidKey;
    NSUInteger generation = ++ctx.capabilityHandshakeGeneration;
    __weak RemoteHelper *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) return;
        KKRemotePeripheralContext *currentCtx = helper.remoteContextsByUUID[uuidKey];
        if (!currentCtx || currentCtx.capabilityHandshakeGeneration != generation || currentCtx.capsVersion != 0) return;
        [helper failContext:currentCtx message:@"ATVV notifications or capability negotiation timed out; reconnecting to the remote"];
    });
    [self requestCapabilitiesIfReadyForContext:ctx];
}

- (void)peripheral:(CBPeripheral *)peripheral didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)characteristic error:(NSError *)error {
    KKRemotePeripheralContext *ctx = [self contextForPeripheral:peripheral];
    if (!ctx) return;
    if (characteristic == ctx.batteryCharacteristic ||
        [characteristic.UUID isEqual:[CBUUID UUIDWithString:BatteryLevelUUID]]) {
        return;
    }
    if (error) {
        [self failContext:ctx message:error.localizedDescription ?: @"ATVV notification setup failed"];
        return;
    }
    if (characteristic == ctx.audioCharacteristic) ctx.audioNotificationReady = characteristic.isNotifying;
    if (characteristic == ctx.controlCharacteristic) ctx.controlNotificationReady = characteristic.isNotifying;
    if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
        self.audioNotificationReady = ctx.audioNotificationReady;
        self.controlNotificationReady = ctx.controlNotificationReady;
    }
    [self requestCapabilitiesIfReadyForContext:ctx];
}

- (void)requestCapabilitiesIfReadyForContext:(KKRemotePeripheralContext *)ctx {
    if (!ctx || self.stopped || ctx.capabilityRequestOutstanding || ctx.capsVersion != 0 ||
        !ctx.peripheral || !ctx.commandCharacteristic || !ctx.audioNotificationReady || !ctx.controlNotificationReady) return;
    ctx.capabilityRequestOutstanding = YES;
    if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
        self.capabilityRequestOutstanding = YES;
    }
    [self writeCommand:[NSData dataWithBytes:(uint8_t[]){0x0A,0x01,0x00,0x00,0x03,0x03} length:6] toContext:ctx];
}

- (void)requestCapabilitiesIfReady {
    KKRemotePeripheralContext *active = [self activeContext];
    if (active) {
        [self requestCapabilitiesIfReadyForContext:active];
        return;
    }
    if (self.stopped || self.capabilityRequestOutstanding || self.capsVersion != 0 ||
        !self.peripheral || !self.commandCharacteristic || !self.audioNotificationReady || !self.controlNotificationReady) return;
    self.capabilityRequestOutstanding = YES;
    [self writeCommand:[NSData dataWithBytes:(uint8_t[]){0x0A,0x01,0x00,0x00,0x03,0x03} length:6]];
}

- (void)failContext:(KKRemotePeripheralContext *)ctx message:(NSString *)message {
    NSMutableDictionary *payload = [@{@"message": message ?: @"ATVV connection failed"} mutableCopy];
    if (ctx.uuidKey.length > 0) payload[@"peripheralUuid"] = ctx.uuidKey;
    Emit(@"device_error", [payload copy]);
    if (ctx.peripheral) [self.central cancelPeripheralConnection:ctx.peripheral];
    else [self retryScan];
}

- (void)failCurrentPeripheral:(NSString *)message {
    KKRemotePeripheralContext *active = [self activeContext];
    if (active) {
        [self failContext:active message:message];
        return;
    }
    Emit(@"device_error", @{@"message": message ?: @"ATVV connection failed"});
    if (self.peripheral) [self.central cancelPeripheralConnection:self.peripheral];
    else [self retryScan];
}

- (void)peripheral:(CBPeripheral *)peripheral didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic error:(NSError *)error {
    KKRemotePeripheralContext *ctx = [self contextForPeripheral:peripheral];
    if (!ctx) return;
    CBUUID *charUUID = characteristic.UUID;
    if (characteristic == ctx.batteryCharacteristic ||
        [charUUID isEqual:[CBUUID UUIDWithString:BatteryLevelUUID]]) {
        if (!error && characteristic.value.length >= 1) {
            const uint8_t *bytes = characteristic.value.bytes;
            NSInteger level = MIN(100, (NSInteger)bytes[0]);
            ctx.batteryLevel = @(level);
            Emit(@"battery_level", @{@"level": @(level), @"peripheralUuid": ctx.uuidKey});
        }
        return;
    }
    if ([charUUID isEqual:[CBUUID UUIDWithString:DISManufacturerNameUUID]] ||
        [charUUID isEqual:[CBUUID UUIDWithString:DISModelNumberUUID]] ||
        [charUUID isEqual:[CBUUID UUIDWithString:DISFirmwareRevisionUUID]] ||
        [charUUID isEqual:[CBUUID UUIDWithString:DISHardwareRevisionUUID]] ||
        [charUUID isEqual:[CBUUID UUIDWithString:DISPnPIDUUID]]) {
        if (error || characteristic.value.length == 0) return;
        if ([charUUID isEqual:[CBUUID UUIDWithString:DISManufacturerNameUUID]]) {
            ctx.disManufacturerName = TrimmedUTF8StringFromDISData(characteristic.value);
        } else if ([charUUID isEqual:[CBUUID UUIDWithString:DISModelNumberUUID]]) {
            ctx.disModelNumber = TrimmedUTF8StringFromDISData(characteristic.value);
        } else if ([charUUID isEqual:[CBUUID UUIDWithString:DISFirmwareRevisionUUID]]) {
            ctx.disFirmwareRevision = TrimmedUTF8StringFromDISData(characteristic.value);
        } else if ([charUUID isEqual:[CBUUID UUIDWithString:DISHardwareRevisionUUID]]) {
            ctx.disHardwareRevision = TrimmedUTF8StringFromDISData(characteristic.value);
        } else if ([charUUID isEqual:[CBUUID UUIDWithString:DISPnPIDUUID]]) {
            KKGoogleDISPnPID pnp;
            if (KKGoogleParseDISPnPID(characteristic.value.bytes, characteristic.value.length, &pnp)) {
                ctx.disVendorID = pnp.vendorId;
                ctx.disProductID = pnp.productId;
                ctx.disHIDVersion = pnp.productVersion;
                ctx.hasDISPnPID = YES;
            }
        }
        if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
            self.disManufacturerName = ctx.disManufacturerName;
            self.disModelNumber = ctx.disModelNumber;
            self.disFirmwareRevision = ctx.disFirmwareRevision;
            self.disHardwareRevision = ctx.disHardwareRevision;
            self.disVendorID = ctx.disVendorID;
            self.disProductID = ctx.disProductID;
            self.disHIDVersion = ctx.disHIDVersion;
            self.hasDISPnPID = ctx.hasDISPnPID;
        }
        Emit(@"device_info", [self metadataPayloadForContext:ctx includeATVV:NO]);
        return;
    }
    if (error || characteristic.value.length == 0) {
        if (error) {
            Emit(@"device_error", @{
                @"message": error.localizedDescription ?: @"Bluetooth notification failed",
                @"peripheralUuid": ctx.uuidKey
            });
        }
        return;
    }
    NSString *uuid = characteristic.UUID.UUIDString.uppercaseString;
    if ([uuid isEqualToString:ATVVAudioUUID]) [self decodeAudio:characteristic.value forContext:ctx];
    else [self handleControl:characteristic.value forContext:ctx];
}

- (void)handleControl:(NSData *)data forContext:(KKRemotePeripheralContext *)ctx {
    if (data.length == 0 || !ctx) return;
    const uint8_t *b = data.bytes;
    if (b[0] == 0x0B) {
        [self parseCapabilities:data forContext:ctx];
        return;
    }

    BOOL voiceEnabled = [self voiceKeyEnabledForContext:ctx];
    BOOL isCapturingThis = (self.keepCaptureOpen &&
                            self.capturingPeripheralUUID.length > 0 &&
                            [self.capturingPeripheralUUID isEqualToString:ctx.uuidKey]);

    if (!voiceEnabled) {
        if (b[0] == 0x04 && data.length >= 2 && b[1] == 0x03) {
            if (!isCapturingThis) {
                if (ctx.capsVersion == 0x0100 && data.length >= 4) {
                    ctx.streamID = b[3];
                }
                [self closeMicrophoneForcefullyOnContext:ctx];
            }
            if (!ctx.remappedATVVVoiceDown) {
                ctx.remappedATVVVoiceDown = YES;
                Emit(@"button_down", @{@"buttonId": @"09", @"source": @"atvv", @"peripheralUuid": ctx.uuidKey});
            }
            return;
        }
        if (b[0] == 0x08) {
            if (!ctx.remappedATVVVoiceDown) {
                ctx.remappedATVVVoiceDown = YES;
                Emit(@"button_down", @{@"buttonId": @"09", @"source": @"atvv", @"peripheralUuid": ctx.uuidKey});
            }
            return;
        }
        if (b[0] == 0x00 && ctx.remappedATVVVoiceDown) {
            ctx.remappedATVVVoiceDown = NO;
            Emit(@"button_up", @{@"buttonId": @"09", @"source": @"atvv", @"peripheralUuid": ctx.uuidKey});
            if (!isCapturingThis) {
                return;
            }
        }
    }

    if (self.keepCaptureOpen && self.capturingPeripheralUUID.length > 0 &&
        ![self.capturingPeripheralUUID isEqualToString:ctx.uuidKey]) {
        if (b[0] == 0x04 && data.length >= 2 && b[1] == 0x03) {
            if (ctx.capsVersion == 0x0100 && data.length >= 4) {
                ctx.streamID = b[3];
            }
            [self closeMicrophoneForcefullyOnContext:ctx];
        }
        return;
    }

    [self activateContext:ctx];
    BOOL prevGate = self.voiceKeyCaptureEnabled;
    self.voiceKeyCaptureEnabled = voiceEnabled;
    [self handleControl:data];
    self.voiceKeyCaptureEnabled = prevGate;
    [self saveLegacyATVVStateToContext:ctx];
}

- (void)parseCapabilities:(NSData *)data forContext:(KKRemotePeripheralContext *)ctx {
    if (!ctx || data.length < 3) return;
    KKATVVCapabilities caps;
    if (!KKATVVParseCapabilities(data.bytes, data.length, &caps)) {
        const uint8_t *b = data.bytes;
        uint16_t version = (uint16_t)b[1] << 8 | b[2];
        if (version == KK_ATVV_VERSION_0_4 || version == KK_ATVV_VERSION_1_0) {
            ctx.capsVersion = 0;
            [self failContext:ctx message:@"Remote does not advertise supported ADPCM codecs"];
        } else {
            [self failContext:ctx message:@"Unsupported ATVV protocol version"];
        }
        return;
    }
    ctx.capsVersion = caps.version;
    ctx.codec = caps.selectedCodec;
    ctx.frameSize = caps.frameSize;
    ctx.delayedHostOpenAwaitingAudio = NO;
    ctx.delayedHostOpenPendingCheck = NO;
    ctx.predictor = 0;
    ctx.stepIndex = 0;
    ctx.sequence = 0;
    ctx.capabilityRequestOutstanding = NO;
    ctx.capabilityHandshakeGeneration++;

    NSDictionary *payload = [self metadataPayloadForContext:ctx includeATVV:YES];
    if ([self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
        self.capsVersion = ctx.capsVersion;
        self.codec = ctx.codec;
        self.frameSize = ctx.frameSize;
        self.delayedHostOpenAwaitingAudio = ctx.delayedHostOpenAwaitingAudio;
        self.delayedHostOpenPendingCheck = ctx.delayedHostOpenPendingCheck;
        self.predictor = ctx.predictor;
        self.stepIndex = ctx.stepIndex;
        self.sequence = ctx.sequence;
        self.capabilityRequestOutstanding = ctx.capabilityRequestOutstanding;
    }
    Emit(@"device_ready", payload);
    if (self.capturingPeripheralUUID.length > 0 &&
        [self.capturingPeripheralUUID isEqualToString:ctx.uuidKey] &&
        (self.pendingMicrophoneOpen || self.keepCaptureOpen)) {
        [self activateContext:ctx];
        [self openMicrophone];
        [self saveLegacyATVVStateToContext:ctx];
    }
}

- (void)decodeAudio:(NSData *)data forContext:(KKRemotePeripheralContext *)ctx {
    if (!ctx) return;
    if (self.capturingPeripheralUUID.length > 0 &&
        ![self.capturingPeripheralUUID isEqualToString:ctx.uuidKey]) {
        return;
    }
    if (![self.activePeripheralUUID isEqualToString:ctx.uuidKey]) {
        [self activateContext:ctx];
    }
    [self decodeAudio:data];
    [self saveLegacyATVVStateToContext:ctx];
}

- (void)handleControl:(NSData *)data {
    if (data.length == 0) return;
    const uint8_t *b = data.bytes;
    switch (b[0]) {
        case 0x00: {
            if (!self.voiceKeyCaptureEnabled || self.remappedATVVVoiceDown) {
                if (self.remappedATVVVoiceDown) {
                    self.remappedATVVVoiceDown = NO;
                    [self emitEvent:@"button_up" fields:@{@"buttonId": @"09", @"source": @"atvv"} withPeripheralUUID:self.activePeripheralUUID];
                }
                if (!self.keepCaptureOpen) {
                    break;
                }
            }
            uint8_t reason = data.length > 1 ? b[1] : 0;
            [self cancelAudioStallWatchdog];
            [self.rolloverStopAckTimer invalidate];
            self.rolloverStopAckTimer = nil;
            self.rolloverClosing = NO;
            if (self.remoteUsesDelayedHostOpenATVV &&
                reason == 0x02 &&
                self.keepCaptureOpen &&
                self.delayedHostOpenAwaitingAudio &&
                self.emittedAudioFrameCount == 0) {
                // JieLi ATVV 1.0 clones emit a stale 00 02 timeout for the initial
                // 04 03 button press ~0.9s after acknowledging host MIC_OPEN (04 00 02 00),
                // then start streaming continuous 128-byte ADPCM frames ~330ms later.
                // Keep isStreaming=YES so incoming frames are decoded without resetting MIC_OPEN.
                if (self.voiceButtonPressed) {
                    self.voiceButtonPressed = NO;
                    [self emitEvent:@"voice_release" fields:@{@"reason": @(reason), @"shortTap": @YES} withPeripheralUUID:self.activePeripheralUUID];
                }
                Emit(@"audio_stop_ignored_stale_button_timeout", @{@"reason": @(reason)});
                [self armMicOpenWatchdog];
                break;
            }
            BOOL wasVoiceButtonPressed = self.voiceButtonPressed;
            BOOL wasDelayedPendingCheck = self.delayedHostOpenPendingCheck;
            NSUInteger framesBeforeStop = self.emittedAudioFrameCount;
            NSUInteger rawFramesBeforeStop = self.audioFrameCount;
            NSTimeInterval stopUptime = NSProcessInfo.processInfo.systemUptime;
            BOOL isDelayedZeroAudioShortTap =
                self.remoteUsesDelayedHostOpenATVV &&
                framesBeforeStop == 0 &&
                rawFramesBeforeStop == 0 &&
                self.lastVoicePressUptime > 0 &&
                (stopUptime - self.lastVoicePressUptime) >= 0.0 &&
                (stopUptime - self.lastVoicePressUptime) <= 1.6;
            if (isDelayedZeroAudioShortTap) {
                self.lastVoicePressUptime = 0;
            }
            self.isStreaming = NO;
            self.pendingMicrophoneOpen = NO;
            self.delayedHostOpenAwaitingAudio = NO;
            self.delayedHostOpenPendingCheck = NO;
            self.lastAudioStopUptime = stopUptime;
            if (wasVoiceButtonPressed) {
                self.voiceButtonPressed = NO;
                if (isDelayedZeroAudioShortTap) {
                    [self emitEvent:@"voice_release" fields:@{@"reason": @(reason), @"shortTap": @YES} withPeripheralUUID:self.activePeripheralUUID];
                } else {
                    [self emitEvent:@"voice_release" fields:@{@"reason": @(reason)} withPeripheralUUID:self.activePeripheralUUID];
                }
            }
            [self emitEvent:@"audio_stop" fields:@{@"reason": @(reason)} withPeripheralUUID:self.activePeripheralUUID];
            self.audioFrameCount = 0;
            self.emittedAudioFrameCount = 0;
            if (self.keepCaptureOpen) {
                if (wasVoiceButtonPressed ||
                    framesBeforeStop > 0 ||
                    rawFramesBeforeStop > 0 ||
                    wasDelayedPendingCheck ||
                    isDelayedZeroAudioShortTap) {
                    self.micOpenRetryCount = 0;
                } else {
                    self.micOpenRetryCount++;
                }
                if (self.micOpenRetryCount > 4) {
                    [self failActiveCaptureWithCode:reason
                                            message:@"Remote repeatedly stopped audio stream with zero frames."];
                } else {
                    Emit(@"audio_reopen_requested", @{@"reason": @(reason), @"frames": @(framesBeforeStop)});
                    if (self.remoteUsesDelayedHostOpenATVV &&
                        (isDelayedZeroAudioShortTap ||
                         (!wasVoiceButtonPressed && reason == 0x02 &&
                          (framesBeforeStop > 0 || rawFramesBeforeStop > 0 || wasDelayedPendingCheck)))) {
                        [self openMicrophone];
                    } else {
                        [self scheduleReopenAfterDelay:self.reopenDelaySeconds];
                    }
                }
            } else {
                [self cancelMicrophoneOpenTimers];
                [self.keepAliveTimer invalidate];
                self.keepAliveTimer = nil;
                Emit(@"audio_stream_stopped", @{@"reason": @(reason), @"frames": @(rawFramesBeforeStop)});
            }
            break;
        }
        case 0x04: {
            if (data.length < 2) return;
            uint8_t reason = b[1];
            if (!self.voiceKeyCaptureEnabled && reason == 0x03) {
                if (!self.keepCaptureOpen) {
                    if (self.capsVersion == 0x0100 && data.length >= 4) {
                        self.streamID = b[3];
                    }
                    self.isStreaming = NO;
                    if (self.commandCharacteristic != nil || [self isATVVReady]) {
                        [self closeMicrophoneForcefully];
                    }
                }
                if (!self.remappedATVVVoiceDown) {
                    self.remappedATVVVoiceDown = YES;
                    [self emitEvent:@"button_down" fields:@{@"buttonId": @"09", @"source": @"atvv"} withPeripheralUUID:self.activePeripheralUUID];
                }
                break;
            }
            if (self.remoteUsesDelayedHostOpenATVV && reason == 0x03) {
                if (self.keepCaptureOpen) {
                    // 2nd voice press while actively recording: keep the active
                    // streamID intact (0x00 if host-opened, or current HTT streamID)
                    // so stop_capture closes the active stream cleanly.
                    self.voiceButtonPressed = NO;
                    [self emitEvent:@"voice_press" fields:@{@"reason": @(reason)} withPeripheralUUID:self.activePeripheralUUID];
                    [self emitEvent:@"voice_release" fields:@{@"reason": @(reason)} withPeripheralUUID:self.activePeripheralUUID];
                    break;
                }
                // 1st voice press from idle on Variant B / JieLi ATVV 1.0 clones:
                // Hold voiceButtonPressed=YES and emit only voice_press so hold-to-talk
                // stops cleanly on physical release (00 02 after audio frames), while
                // short-tap zero-audio 00 02 emits voice_release(shortTap=YES) to latch
                // hands-free mode. Keep isStreaming=YES so clones that stream directly on
                // 04 03 deliver zero-delay audio immediately; if no frames arrive within
                // reopenDelaySeconds after ensure_capture, fall back to host MIC_OPEN {0x0C, 0x00}.
                if (self.capsVersion == 0x0100 && data.length >= 4) {
                    self.codec = b[2];
                    self.streamID = b[3];
                }
                [self.reopenTimer invalidate];
                self.reopenTimer = nil;
                self.isStreaming = YES;
                self.delayedHostOpenPendingCheck = YES;
                self.delayedHostOpenAwaitingAudio = NO;
                self.lastVoicePressUptime = NSProcessInfo.processInfo.systemUptime;
                self.voiceButtonPressed = YES;
                self.audioFrameCount = 0;
                self.emittedAudioFrameCount = 0;
                if (!self.hasPendingSyncBeforeStart) {
                    self.sequence = 0;
                    self.predictor = 0;
                    self.stepIndex = 0;
                }
                self.hasPendingSyncBeforeStart = NO;
                self.previous8kSample = nil;
                [self armCaptureProbe:@"audio_start"];
                [self emitEvent:@"voice_press" fields:@{@"reason": @(reason)} withPeripheralUUID:self.activePeripheralUUID];
                [self emitEvent:@"audio_start" fields:@{
                    @"reason": @(reason),
                    @"streamId": @(self.streamID),
                    @"sampleRate": @(self.codec == 0x02 ? 16000 : 8000),
                    @"delayedHostOpen": @(self.remoteUsesDelayedHostOpenATVV)
                } withPeripheralUUID:self.activePeripheralUUID];
                break;
            }
            if (self.capsVersion == 0x0100 && data.length >= 4) {
                self.codec = b[2];
                self.streamID = b[3];
            }
            [self.reopenTimer invalidate];
            self.reopenTimer = nil;
            self.isStreaming = YES;
            self.delayedHostOpenPendingCheck = NO;
            self.delayedHostOpenAwaitingAudio = (self.remoteUsesDelayedHostOpenATVV && reason == 0x00);
            if (reason == 0x03) {
                self.lastVoicePressUptime = NSProcessInfo.processInfo.systemUptime;
            }
            self.audioFrameCount = 0;
            self.emittedAudioFrameCount = 0;
            // A remote can start directly without START_SEARCH. Wait briefly
            // for the app to authorize a real voice session.
            [self armCaptureProbe:@"audio_start"];
            if (self.keepCaptureOpen) {
                [self startKeepAliveTimer];
                if (!self.micOpenWatchdogTimer) [self armMicOpenWatchdog];
            }
            if (!self.hasPendingSyncBeforeStart) {
                self.sequence = 0;
                self.predictor = 0;
                self.stepIndex = 0;
            }
            self.hasPendingSyncBeforeStart = NO;
            self.previous8kSample = nil;
            if (reason == 0x03 && !self.voiceButtonPressed) {
                self.voiceButtonPressed = YES;
                [self emitEvent:@"voice_press" fields:@{@"reason": @(reason)} withPeripheralUUID:self.activePeripheralUUID];
            }
            [self emitEvent:@"audio_start" fields:@{
                @"reason": @(reason),
                @"streamId": @(self.streamID),
                @"sampleRate": @(self.codec == 0x02 ? 16000 : 8000),
                @"delayedHostOpen": @(self.remoteUsesDelayedHostOpenATVV)
            } withPeripheralUUID:self.activePeripheralUUID];
            break;
        }
        case 0x08: {
            if (!self.voiceKeyCaptureEnabled) {
                if (!self.remappedATVVVoiceDown) {
                    self.remappedATVVVoiceDown = YES;
                    [self emitEvent:@"button_down" fields:@{@"buttonId": @"09", @"source": @"atvv"} withPeripheralUUID:self.activePeripheralUUID];
                }
                break;
            }
            Emit(@"start_search", @{});
            if (!self.voiceButtonPressed) {
                self.voiceButtonPressed = YES;
                [self emitEvent:@"voice_press" fields:@{@"reason": @(0x08)} withPeripheralUUID:self.activePeripheralUUID];
            }
            // This may be the physical voice-key path. Preserve MIC_OPEN, but
            // never allow an unconfirmed search probe to keep capture alive.
            BOOL newProbe = [self armCaptureProbe:@"start_search"];
            if (!self.isStreaming && (self.keepCaptureOpen || newProbe)) [self openMicrophone];
            break;
        }
        case 0x0A:
            if (self.capsVersion == 0x0100 && data.length >= 7) {
                self.codec = b[1];
                self.sequence = (uint16_t)b[2] << 8 | b[3];
                self.predictor = (int16_t)((uint16_t)b[4] << 8 | b[5]);
                self.stepIndex = MIN(88, b[6]);
                self.hasPendingSyncBeforeStart = !self.isStreaming;
                self.previous8kSample = nil;
                Emit(@"audio_sync", @{@"sequence": @(self.sequence), @"sampleRate": @(self.codec == 0x02 ? 16000 : 8000)});
            }
            break;
        case 0x0B:
            [self parseCapabilities:data];
            break;
        case 0x0C: {
            NSUInteger code = data.length >= 3 ? ((NSUInteger)b[1] << 8) | b[2] : 65535;
            if (self.keepCaptureOpen && self.micOpenRetryCount < 4) {
                self.isStreaming = NO;
                Emit(@"mic_open_retry_scheduled", @{
                    @"code": @(code),
                    @"attempt": @(self.micOpenRetryCount + 1)
                });
                if (!self.micOpenWatchdogTimer && !self.reopenTimer) {
                    [self armMicOpenWatchdog];
                }
            } else {
                [self failActiveCaptureWithCode:code message:nil];
            }
            break;
        }
        default:
            break;
    }
}

- (void)parseCapabilities:(NSData *)data {
    if (data.length < 3) return;
    KKATVVCapabilities caps;
    if (!KKATVVParseCapabilities(data.bytes, data.length, &caps)) {
        const uint8_t *b = data.bytes;
        uint16_t version = (uint16_t)b[1] << 8 | b[2];
        if (version == KK_ATVV_VERSION_0_4 || version == KK_ATVV_VERSION_1_0) {
            self.capsVersion = 0;
            [self failCurrentPeripheral:@"Remote does not advertise supported ADPCM codecs"];
        } else {
            [self failCurrentPeripheral:@"Unsupported ATVV protocol version"];
        }
        return;
    }
    self.capsVersion = caps.version;
    self.codec = caps.selectedCodec;
    self.frameSize = caps.frameSize;
    self.delayedHostOpenAwaitingAudio = NO;
    self.delayedHostOpenPendingCheck = NO;
    self.predictor = 0;
    self.stepIndex = 0;
    self.sequence = 0;
    self.capabilityRequestOutstanding = NO;
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self) {
        _testATVVReady = YES;
    }
#endif
    Emit(@"device_ready", [self currentDeviceMetadataPayloadIncludingATVV:YES]);
    if (self.pendingMicrophoneOpen || self.keepCaptureOpen) [self openMicrophone];
}

- (void)decodeADPCMBytes:(const uint8_t *)bytes length:(NSUInteger)length intoSamples:(int16_t *)output {
    ATVVADPCMState state = {(int32_t)self.predictor, (int)self.stepIndex};
    for (NSUInteger i = 0; i < length; i++) {
        output[i * 2] = ATVVADPCMDecodeNibble((bytes[i] >> 4) & 0x0F, &state);
        output[i * 2 + 1] = ATVVADPCMDecodeNibble(bytes[i] & 0x0F, &state);
    }
    self.predictor = state.predictor;
    self.stepIndex = state.stepIndex;
}

- (void)decodeAudio:(NSData *)data {
    if (!self.isStreaming || self.codec == 0) return;
    self.audioFrameCount++;
    if (self.audioFrameCount == 1 || self.audioFrameCount % 100 == 0) {
        Emit(@"audio_stream_progress", @{@"frames": @(self.audioFrameCount), @"bytes": @(data.length)});
    }
    uint16_t frameSequence = self.sequence;
    NSMutableData *sampleData = nil;
    NSUInteger sampleCount = 0;
    if (self.capsVersion == 0x0004) {
        if (data.length != self.frameSize || data.length < 6) return;
        const uint8_t *b = data.bytes;
        frameSequence = (uint16_t)b[0] << 8 | b[1];
        self.predictor = (int16_t)((uint16_t)b[3] << 8 | b[4]);
        self.stepIndex = MIN(88, b[5]);
        NSUInteger payloadLen = data.length - 6;
        sampleCount = 1 + payloadLen * 2;
        sampleData = [NSMutableData dataWithLength:sampleCount * sizeof(int16_t)];
        int16_t *samples = (int16_t *)sampleData.mutableBytes;
        samples[0] = (int16_t)self.predictor;
        [self decodeADPCMBytes:(b + 6) length:payloadLen intoSamples:(samples + 1)];
    } else {
        sampleCount = data.length * 2;
        if (sampleCount == 0) return;
        sampleData = [NSMutableData dataWithLength:sampleCount * sizeof(int16_t)];
        int16_t *samples = (int16_t *)sampleData.mutableBytes;
        [self decodeADPCMBytes:(const uint8_t *)data.bytes length:data.length intoSamples:samples];
        self.sequence++;
    }
    [self emitPCMSamples:(const int16_t *)sampleData.bytes
                   count:sampleCount
                sequence:frameSequence
               inputRate:(self.codec == 0x02 ? 16000 : 8000)];
}

- (void)emitPCMSamples:(const int16_t *)samples count:(NSUInteger)count sequence:(uint16_t)sequence inputRate:(NSInteger)inputRate {
    ATVVCaptureGate gate = self.captureGate;
    if (!samples || count == 0 || !ATVVCaptureMayEmit(&gate)) return;
    self.emittedAudioFrameCount++;
    self.lastAudioFrameUptime = NSProcessInfo.processInfo.systemUptime;
    self.delayedHostOpenAwaitingAudio = NO;
    self.delayedHostOpenPendingCheck = NO;
    [self.reopenTimer invalidate];
    self.reopenTimer = nil;
    [self.micOpenWatchdogTimer invalidate];
    self.micOpenWatchdogTimer = nil;
    self.micOpenRetryCount = 0;
    if (!self.rolloverClosing) {
        self.midCaptureReopen = NO;
        [self armAudioStallWatchdogIfNeeded];
        [self trackSegmentSamples:samples count:count];
    }

    NSMutableData *pcm = nil;
    if (inputRate == 16000) {
        pcm = [NSMutableData dataWithLength:count * 2];
        uint8_t *bytes = (uint8_t *)pcm.mutableBytes;
        for (NSUInteger i = 0; i < count; i++) {
            uint16_t bits = (uint16_t)samples[i];
            bytes[i * 2] = (uint8_t)(bits & 0xFF);
            bytes[i * 2 + 1] = (uint8_t)((bits >> 8) & 0xFF);
        }
    } else {
        NSMutableData *outputData = [NSMutableData dataWithLength:count * 2 * sizeof(int16_t)];
        int16_t previous = self.previous8kSample ? self.previous8kSample.shortValue : 0;
        bool hasPrevious = self.previous8kSample != nil;
        size_t outputCount = ATVVUpsampleLinear8k(samples, count, (int16_t *)outputData.mutableBytes, &previous, &hasPrevious);
        self.previous8kSample = hasPrevious ? @(previous) : nil;
        const int16_t *upsampled = (const int16_t *)outputData.bytes;
        pcm = [NSMutableData dataWithLength:outputCount * 2];
        uint8_t *bytes = (uint8_t *)pcm.mutableBytes;
        for (size_t i = 0; i < outputCount; i++) {
            uint16_t bits = (uint16_t)upsampled[i];
            bytes[i * 2] = (uint8_t)(bits & 0xFF);
            bytes[i * 2 + 1] = (uint8_t)((bits >> 8) & 0xFF);
        }
    }
    Emit(@"audio_frame", @{
        @"sequence": @(sequence),
        @"sampleRate": @16000,
        @"pcmBase64": [pcm base64EncodedStringWithOptions:0]
    });
}

// A short provisional opening preserves the legacy 0x08/physical-key path.
// No PCM is emitted before ensure_capture. If the app never authorizes it,
// force a stop; stale timers are invalidated by generation on stop/reconnect.
- (BOOL)armCaptureProbe:(NSString *)origin {
    ATVVCaptureGate gate = self.captureGate;
    uint64_t token = 0;
    if (!ATVVCaptureBeginProbe(&gate, &token)) return NO;
    self.captureGate = gate;
    NSString *boundUUID = [self.activePeripheralUUID copy];
    KKRemotePeripheralContext *initialCtx = boundUUID.length > 0 ? self.remoteContextsByUUID[boundUUID] : nil;
    CBPeripheral *boundPeripheral = initialCtx.peripheral;
    self.probePeripheralUUID = boundUUID;
    NSTimeInterval timeoutSeconds = self.captureProbeTimeoutSeconds > 0 ? self.captureProbeTimeoutSeconds : 2.0;
    NSInteger timeoutMs = (NSInteger)llround(timeoutSeconds * 1000.0);
    NSMutableDictionary *startPayload = [@{@"origin": origin ?: @"unknown", @"timeoutMs": @(timeoutMs)} mutableCopy];
    if (boundUUID.length > 0) startPayload[@"peripheralUuid"] = boundUUID;
    Emit(@"capture_probe_started", [startPayload copy]);
    __weak RemoteHelper *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeoutSeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) return;
        ATVVCaptureGate current = helper.captureGate;
        if (!ATVVCaptureExpireProbe(&current, token)) return;
        helper.captureGate = current;
        if (boundUUID.length > 0 && [helper.probePeripheralUUID isEqualToString:boundUUID]) {
            helper.probePeripheralUUID = nil;
        }
        if (boundUUID.length > 0) {
            KKRemotePeripheralContext *boundCtx = helper.remoteContextsByUUID[boundUUID];
            if (!boundCtx ||
                (boundPeripheral && boundCtx.peripheral != boundPeripheral) ||
                (boundCtx.peripheral && boundCtx.peripheral.state != CBPeripheralStateConnected)) {
                return;
            }
            if ([helper.activePeripheralUUID isEqualToString:boundUUID]) {
                helper.keepCaptureOpen = NO;
                helper.pendingMicrophoneOpen = NO;
                helper.delayedHostOpenAwaitingAudio = NO;
                helper.delayedHostOpenPendingCheck = NO;
                [helper cancelMicrophoneOpenTimers];
                [helper.keepAliveTimer invalidate];
                helper.keepAliveTimer = nil;
                [helper closeMicrophoneForcefully];
                helper.isStreaming = NO;
                [helper saveLegacyATVVStateToContext:boundCtx];
            } else {
                boundCtx.delayedHostOpenAwaitingAudio = NO;
                boundCtx.delayedHostOpenPendingCheck = NO;
                [helper closeMicrophoneForcefullyOnContext:boundCtx];
                boundCtx.isStreaming = NO;
            }
            Emit(@"capture_probe_timeout", @{
                @"message": @"Remote capture stopped: the application did not authorize a voice session.",
                @"peripheralUuid": boundUUID
            });
            Emit(@"mic_open_error", @{
                @"message": @"Voice session authorization timed out.",
                @"code": @0,
                @"peripheralUuid": boundUUID
            });
            return;
        }
        helper.keepCaptureOpen = NO;
        helper.pendingMicrophoneOpen = NO;
        helper.delayedHostOpenAwaitingAudio = NO;
        helper.delayedHostOpenPendingCheck = NO;
        [helper cancelMicrophoneOpenTimers];
        [helper.keepAliveTimer invalidate];
        helper.keepAliveTimer = nil;
        [helper closeMicrophoneForcefully];
        helper.isStreaming = NO;
        Emit(@"capture_probe_timeout", @{@"message": @"Remote capture stopped: the application did not authorize a voice session."});
        Emit(@"mic_open_error", @{@"message": @"Voice session authorization timed out.", @"code": @0});
    });
    return YES;
}

- (void)openMicrophone {
    if (![self isATVVReady]) {
        self.pendingMicrophoneOpen = YES;
        Log(@"ATVV microphone request deferred until capability negotiation completes.");
        return;
    }
    if (self.isStreaming) {
        if (self.keepCaptureOpen && self.emittedAudioFrameCount == 0 && !self.micOpenWatchdogTimer) {
            [self armMicOpenWatchdog];
        }
        return;
    }
    [self.reopenTimer invalidate];
    self.reopenTimer = nil;
    self.pendingMicrophoneOpen = NO;
    self.predictor = 0;
    self.stepIndex = 0;
    self.sequence = 0;
    self.previous8kSample = nil;
    uint8_t bytesV04[] = {0x0C, 0x00, (uint8_t)self.codec};
    uint8_t bytesV10[] = {0x0C, 0x00};
    NSData *command = self.capsVersion == 0x0004
        ? [NSData dataWithBytes:bytesV04 length:sizeof(bytesV04)]
        : [NSData dataWithBytes:bytesV10 length:sizeof(bytesV10)];
    [self writeCommand:command];
    Emit(@"mic_open_requested", @{});
    if (self.keepCaptureOpen) {
        [self armMicOpenWatchdog];
    }
}

- (void)closeMicrophoneForcefullyOnContext:(KKRemotePeripheralContext *)ctx {
    if (!ctx) return;
    if (!ctx.peripheral || !ctx.commandCharacteristic) {
        ctx.isStreaming = NO;
        return;
    }
    uint8_t bytesV04[] = {0x0D};
    uint8_t bytesV10[] = {0x0D, ctx.streamID};
    NSData *command = ctx.capsVersion == 0x0004
        ? [NSData dataWithBytes:bytesV04 length:sizeof(bytesV04)]
        : [NSData dataWithBytes:bytesV10 length:sizeof(bytesV10)];
    [self writeCommand:command toContext:ctx];
    ctx.isStreaming = NO;
}

- (void)closeMicrophoneForcefully {
    self.pendingMicrophoneOpen = NO;
    [self cancelMicrophoneOpenTimers];
    BOOL canWrite = (self.commandCharacteristic != nil);
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self && self.testATVVReady) {
        canWrite = YES;
    }
#endif
    if (!canWrite) {
        self.isStreaming = NO;
        return;
    }
    uint8_t bytesV04[] = {0x0D};
    uint8_t bytesV10[] = {0x0D, self.streamID};
    NSData *command = self.capsVersion == 0x0004
        ? [NSData dataWithBytes:bytesV04 length:sizeof(bytesV04)]
        : [NSData dataWithBytes:bytesV10 length:sizeof(bytesV10)];
    [self writeCommand:command];
    self.isStreaming = NO;
    Emit(@"audio_closed", @{});
    Emit(@"mic_close_requested", @{});
}

- (void)writeCommand:(NSData *)data toContext:(KKRemotePeripheralContext *)ctx {
    if (!ctx || !ctx.peripheral || !ctx.commandCharacteristic) return;
    CBCharacteristicWriteType type = (ctx.commandCharacteristic.properties & CBCharacteristicPropertyWrite)
        ? CBCharacteristicWriteWithResponse
        : CBCharacteristicWriteWithoutResponse;
    [ctx.peripheral writeValue:data forCharacteristic:ctx.commandCharacteristic type:type];
}

- (void)writeCommand:(NSData *)data {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self) {
        if (self.onWriteCommand) {
            self.onWriteCommand(data);
        }
        if (!self.peripheral || !self.commandCharacteristic) {
            return;
        }
    }
#endif
    if (!self.peripheral || !self.commandCharacteristic) return;
    CBCharacteristicWriteType type = (self.commandCharacteristic.properties & CBCharacteristicPropertyWrite)
        ? CBCharacteristicWriteWithResponse
        : CBCharacteristicWriteWithoutResponse;
    [self.peripheral writeValue:data forCharacteristic:self.commandCharacteristic type:type];
}

- (void)startKeepAliveTimer {
    if (self.keepAliveTimer) return;
    __weak RemoteHelper *weakSelf = self;
    self.keepAliveTimer = [NSTimer scheduledTimerWithTimeInterval:4.0 repeats:YES block:^(NSTimer *timer) {
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped || !helper.keepCaptureOpen) {
            [timer invalidate];
            if (helper.keepAliveTimer == timer) helper.keepAliveTimer = nil;
            return;
        }
        if (!helper.isStreaming || helper.capsVersion == 0) return;
        if (helper.capsVersion == 0x0004) {
            uint8_t b[] = {0x0C, 0x00, (uint8_t)helper.codec};
            [helper writeCommand:[NSData dataWithBytes:b length:sizeof(b)]];
        } else {
            uint8_t b[] = {0x0E, helper.streamID};
            [helper writeCommand:[NSData dataWithBytes:b length:sizeof(b)]];
        }
    }];
}

- (void)retryScan {
    if (self.stopped || ![self isBluetoothPoweredOn] || [self discoveryShouldStop]) return;
    self.scanningEmitted = NO;
    [self startDiscoveryWindowWithDuration:6.0];
}

- (uint16_t)keyCodeForName:(NSString *)name {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return UINT16_MAX;
    static NSDictionary<NSString *, NSNumber *> *keyMap;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keyMap = @{
            @"F1": @0x7A, @"F2": @0x78, @"F3": @0x63, @"F4": @0x76,
            @"F5": @0x60, @"F6": @0x61, @"F7": @0x62, @"F8": @0x64,
            @"F9": @0x65, @"F10": @0x6D, @"F11": @0x67, @"F12": @0x6F,
            @"A": @0x00, @"B": @0x0B, @"C": @0x08, @"D": @0x02, @"E": @0x0E,
            @"F": @0x03, @"G": @0x05, @"H": @0x04, @"I": @0x22, @"J": @0x26,
            @"K": @0x28, @"L": @0x25, @"M": @0x2E, @"N": @0x2D, @"O": @0x1F,
            @"P": @0x23, @"Q": @0x0C, @"R": @0x0F, @"S": @0x01, @"T": @0x11,
            @"U": @0x20, @"V": @0x09, @"W": @0x0D, @"X": @0x07, @"Y": @0x10, @"Z": @0x06,
            @"0": @0x1D, @"1": @0x12, @"2": @0x13, @"3": @0x14, @"4": @0x15,
            @"5": @0x17, @"6": @0x16, @"7": @0x1A, @"8": @0x1C, @"9": @0x19,
            @"SPACE": @0x31, @"RETURN": @0x24, @"ESCAPE": @(kEscapeKeyCode),
            @"TAB": @0x30, @"BACKSPACE": @0x33, @"FORWARDDELETE": @0x75,
            @"HOME": @0x73, @"END": @0x77, @"PAGEUP": @0x74, @"PAGEDOWN": @0x79,
            @"ARROWUP": @0x7E, @"ARROWDOWN": @0x7D, @"ARROWLEFT": @0x7B, @"ARROWRIGHT": @0x7C,
            @"LEFTCOMMAND": @0x37, @"RIGHTCOMMAND": @0x36,
            @"LEFTOPTION": @0x3A, @"RIGHTOPTION": @0x3D,
            @"LEFTCONTROL": @0x3B, @"RIGHTCONTROL": @0x3E,
            @"LEFTSHIFT": @0x38, @"RIGHTSHIFT": @0x3C,
            @"FN": @0x3F
        };
    });
    NSNumber *code = keyMap[name.uppercaseString];
    return code ? code.unsignedShortValue : UINT16_MAX;
}

- (BOOL)isModifierTriggerKey:(NSString *)key {
    if (![key isKindOfClass:[NSString class]]) return NO;
    static NSSet<NSString *> *modifierKeys;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        modifierKeys = [NSSet setWithArray:@[
            @"LeftCommand", @"RightCommand", @"LeftOption", @"RightOption",
            @"LeftControl", @"RightControl", @"LeftShift", @"RightShift", @"Fn"
        ]];
    });
    return [modifierKeys containsObject:key];
}

- (CGEventFlags)flagsForModifiers:(NSArray<NSString *> *)modifiers {
    if (![modifiers isKindOfClass:[NSArray class]]) return 0;
    CGEventFlags flags = 0;
    for (id rawName in modifiers) {
        if (![rawName isKindOfClass:[NSString class]]) continue;
        NSString *modifier = ((NSString *)rawName).lowercaseString;
        if ([modifier isEqualToString:@"command"] || [modifier isEqualToString:@"cmd"]) flags |= kCGEventFlagMaskCommand;
        else if ([modifier isEqualToString:@"option"] || [modifier isEqualToString:@"alt"]) flags |= kCGEventFlagMaskAlternate;
        else if ([modifier isEqualToString:@"control"] || [modifier isEqualToString:@"ctrl"]) flags |= kCGEventFlagMaskControl;
        else if ([modifier isEqualToString:@"shift"]) flags |= kCGEventFlagMaskShift;
        else if ([modifier isEqualToString:@"fn"]) flags |= kCGEventFlagMaskSecondaryFn;
    }
    return flags;
}

- (void)teardownKeyboardTap {
    [self stopTapOrderGuard];
    self.physicalEscapeDown = NO;
    self.appSwitcherEscapeDown = NO;
    if (self.eventTap) {
        CGEventTapEnable(self.eventTap, false);
        CFMachPortInvalidate(self.eventTap);
    }
    if (self.eventTapSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), self.eventTapSource, kCFRunLoopCommonModes);
        CFRelease(self.eventTapSource);
        self.eventTapSource = NULL;
    }
    if (self.eventTap) {
        CFRelease(self.eventTap);
        self.eventTap = NULL;
    }
}

- (void)restartKeyboardTap {
    if (self.keyboardTriggerDown) Emit(@"keyboard_trigger_up", @{@"interrupted": @YES, @"passThrough": @(JSONBool(self.keyboardConfig, @"passThrough", NO))});
    BOOL preservePhysicalEscape = self.physicalEscapeDown;
    BOOL preserveAppSwitcherEscape = self.appSwitcherEscapeDown;
    [self teardownKeyboardTap];
    self.keyboardTriggerDown = NO;
    self.modifierTriggerPending = NO;
    self.modifierChording = NO;
    self.modifierTriggerGeneration++;
    self.keyboardModifierState = (KKModifierState){0};
    self.escapeCancelDown = NO;
    BOOL captureCancelOnly = JSONBool(self.keyboardConfig, @"captureCancelOnly", NO);
    BOOL keyboardTriggerEnabled = JSONBool(self.keyboardConfig, @"enabled", NO);
    BOOL listenConfiguredTrigger = keyboardTriggerEnabled || captureCancelOnly;
    if (!listenConfiguredTrigger && !self.escapeCancelActive && !self.appSwitcherActive && !preserveAppSwitcherEscape) return;
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self) {
        self.physicalEscapeDown = preservePhysicalEscape;
        self.appSwitcherEscapeDown = preserveAppSwitcherEscape;
        return;
    }
#endif
    NSString *key = captureCancelOnly ? @"Escape" : (JSONString(self.keyboardConfig, @"key") ?: @"Fn");
    if (listenConfiguredTrigger && [self keyCodeForName:key] == UINT16_MAX) {
        Emit(@"keyboard_trigger_error", @{@"message": @"Unsupported keyboard shortcut key"});
        return;
    }
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown)
        | CGEventMaskBit(kCGEventKeyUp)
        | CGEventMaskBit(kCGEventFlagsChanged);
    if (keyboardTriggerEnabled && !captureCancelOnly && [self isModifierTriggerKey:key]) {
        mask |= CGEventMaskBit(kCGEventScrollWheel)
            | CGEventMaskBit(kCGEventLeftMouseDown)
            | CGEventMaskBit(kCGEventRightMouseDown)
            | CGEventMaskBit(kCGEventOtherMouseDown)
            | CGEventMaskBit(29)  // NSEventTypeGesture
            | CGEventMaskBit(30)  // NSEventTypeMagnify
            | CGEventMaskBit(32); // NSEventTypeSmartMagnify
    }
    if (self.escapeCancelActive && self.activeHeldModifierKeyCode != UINT16_MAX) {
        mask |= CGEventMaskBit(kCGEventLeftMouseDown)
            | CGEventMaskBit(kCGEventRightMouseDown)
            | CGEventMaskBit(kCGEventOtherMouseDown);
    }
    self.eventTap = CGEventTapCreate(
        kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
        mask, KeyboardEventCallback, (__bridge void *)self
    );
    if (!self.eventTap) {
        self.eventTap = CGEventTapCreate(
            kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
            mask, KeyboardEventCallback, (__bridge void *)self
        );
    }
    if (!self.eventTap) {
        (void)AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{
            (__bridge NSString *)kAXTrustedCheckOptionPrompt: @NO
        });
        NSString *source = (self.appSwitcherActive || preserveAppSwitcherEscape) ? @"app-switcher" :
            self.escapeCancelActive ? @"escape-cancel" : @"keyboard-trigger";
        NSString *permName = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            ? @"设备控制和数据访问"
            : @"辅助功能";
        NSString *message = [NSString stringWithFormat:@"请在系统设置的「隐私与安全性 › %@」中，允许 kkMic Remote Helper。", permName];
        Emit(@"permission_required", @{
            @"permission": @"accessibility",
            @"source": source,
            @"message": message
        });
        return;
    }
    self.eventTapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, self.eventTap, 0);
    if (self.eventTapSource) {
        self.physicalEscapeDown = preservePhysicalEscape;
        self.appSwitcherEscapeDown = preserveAppSwitcherEscape;
        CFRunLoopAddSource(CFRunLoopGetMain(), self.eventTapSource, kCFRunLoopCommonModes);
        CGEventTapEnable(self.eventTap, true);
        [self startTapOrderGuard];
        if (listenConfiguredTrigger) {
            Emit(@"keyboard_trigger_ready", @{@"key": key, @"captureCancelOnly": @(captureCancelOnly), @"passThrough": @(JSONBool(self.keyboardConfig, @"passThrough", NO))});
        }
        if (self.escapeCancelActive) Emit(@"keyboard_escape_cancel_ready", @{@"enabled": @YES});
    } else {
        [self teardownKeyboardTap];
    }
}

- (void)handleWorkspaceApplicationDeactivated:(NSNotification *)notification {
    if (self.stopped || !self.eventTap) return;
    if (self.keyboardTriggerDown || self.escapeCancelDown || self.appSwitcherActive) return;
    NSRunningApplication *deactivatedApp = notification.userInfo[NSWorkspaceApplicationKey];
    NSString *bundleId = deactivatedApp.bundleIdentifier.lowercaseString ?: @"";
    if ([bundleId hasPrefix:@"com.bytedance.inputmethod.doubaoime"] ||
        [bundleId hasPrefix:@"com.tencent.inputmethod.wetype"]) {
        [self restartKeyboardTap];
    }
}

- (void)startTapOrderGuard {
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self
                                                                  name:NSWorkspaceDidDeactivateApplicationNotification
                                                                object:nil];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(handleWorkspaceApplicationDeactivated:)
                                                               name:NSWorkspaceDidDeactivateApplicationNotification
                                                             object:nil];
}

- (void)stopTapOrderGuard {
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self
                                                                  name:NSWorkspaceDidDeactivateApplicationNotification
                                                                object:nil];
}

- (void)stripActiveHeldModifierFlagsFromEvent:(CGEventRef)event {
    if (self.activeHeldModifierKeyCode == UINT16_MAX) return;
    uint64_t agg = 0, side = 0, grp = 0;
    if (KKModifierMasks(self.activeHeldModifierKeyCode, &agg, &side, &grp)) {
        uint64_t eventFlags = (uint64_t)CGEventGetFlags(event);
        uint64_t clearMask = ((eventFlags & (grp & ~side)) == 0) ? (agg | side) : side;
        CGEventSetFlags(event, (CGEventFlags)(eventFlags & ~clearMask));
    }
    self.activeHeldModifierKeyCode = UINT16_MAX;
}

- (BOOL)handleKeyboardType:(CGEventType)type event:(CGEventRef)event {
    int64_t syntheticMarker = CGEventGetIntegerValueField(event, kCGEventSourceUserData);
    if (syntheticMarker == kSyntheticKeyMarker) return NO;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (self.keyboardTriggerDown) Emit(@"keyboard_trigger_up", @{@"interrupted": @YES, @"passThrough": @(JSONBool(self.keyboardConfig, @"passThrough", NO))});
        self.keyboardTriggerDown = NO;
        self.modifierTriggerPending = NO;
        self.modifierChording = NO;
        self.modifierTriggerGeneration++;
        self.escapeCancelDown = NO;
        self.physicalEscapeDown = NO;
        self.appSwitcherEscapeDown = NO;
        self.keyboardModifierState = (KKModifierState){0};
        if (self.eventTap) {
            CGEventTapEnable(self.eventTap, true);
            Emit(@"keyboard_tap_reenabled", @{});
        }
        return NO;
    }
    uint16_t eventKeyCode = (uint16_t)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    if (eventKeyCode == kEscapeKeyCode) {
        if (type == kCGEventKeyDown) {
            self.physicalEscapeDown = YES;
        } else if (type == kCGEventKeyUp) {
            self.physicalEscapeDown = NO;
        }
    }
    if (self.appSwitcherEscapeDown && type == kCGEventKeyUp && eventKeyCode == kEscapeKeyCode) {
        self.appSwitcherEscapeDown = NO;
        BOOL listenConfiguredTrigger = JSONBool(self.keyboardConfig, @"enabled", NO) || JSONBool(self.keyboardConfig, @"captureCancelOnly", NO);
        if (!listenConfiguredTrigger && !self.escapeCancelActive && !self.appSwitcherActive && !self.stopped) {
            __weak RemoteHelper *weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                RemoteHelper *helper = weakSelf;
                if (helper && !helper.stopped) [helper restartKeyboardTap];
            });
        }
        return YES;
    }
    if (self.appSwitcherActive && eventKeyCode == kEscapeKeyCode) {
        if (type == kCGEventKeyDown) {
            if (!self.appSwitcherEscapeDown) {
                self.appSwitcherEscapeDown = YES;
                [self finishAppSwitcher:NO];
            }
            return YES;
        }
        if (type == kCGEventKeyUp) {
            BOOL consumeRelease = self.appSwitcherEscapeDown;
            self.appSwitcherEscapeDown = NO;
            return consumeRelease;
        }
    }
    if (self.escapeCancelActive &&
        eventKeyCode == kEscapeKeyCode) {
        if (type == kCGEventKeyDown) {
            [self stripActiveHeldModifierFlagsFromEvent:event];
            if (!self.escapeCancelDown) {
                self.escapeCancelDown = YES;
                Emit(@"keyboard_cancel_session", @{});
            }
            return NO;
        }
        if (type == kCGEventKeyUp) {
            self.escapeCancelDown = NO;
            return NO;
        }
    }
    if (self.escapeCancelActive && self.activeHeldModifierKeyCode != UINT16_MAX) {
        BOOL isConfiguredNonModifierTrigger = NO;
        if (type == kCGEventKeyDown &&
            JSONBool(self.keyboardConfig, @"enabled", NO) &&
            !JSONBool(self.keyboardConfig, @"captureCancelOnly", NO)) {
            NSString *triggerKey = JSONString(self.keyboardConfig, @"key") ?: @"Fn";
            if (![self isModifierTriggerKey:triggerKey]) {
                uint16_t triggerCode = [self keyCodeForName:triggerKey];
                if (triggerCode != UINT16_MAX && eventKeyCode == triggerCode) {
                    NSArray<NSString *> *triggerModifiers = JSONStringArray(self.keyboardConfig, @"modifiers");
                    CGEventFlags expectedFlags = [self flagsForModifiers:triggerModifiers];
                    if (expectedFlags == 0 || (CGEventGetFlags(event) & expectedFlags) == expectedFlags) {
                        isConfiguredNonModifierTrigger = YES;
                    }
                }
            }
        }
        BOOL isHeldModifierInterrupter = (type == kCGEventLeftMouseDown)
            || (type == kCGEventRightMouseDown)
            || (type == kCGEventOtherMouseDown)
            || (type == kCGEventKeyDown &&
                eventKeyCode != self.activeHeldModifierKeyCode &&
                eventKeyCode != kEscapeKeyCode &&
                !isConfiguredNonModifierTrigger);
        if (isHeldModifierInterrupter) {
            [self stripActiveHeldModifierFlagsFromEvent:event];
            Emit(@"keyboard_cancel_session", @{@"reason": @"interrupted_held_modifier"});
            return NO;
        }
    }
    if (JSONBool(self.keyboardConfig, @"captureCancelOnly", NO)) {
        if (eventKeyCode != kEscapeKeyCode) return NO;
        if (type == kCGEventKeyDown) {
            if (!self.keyboardTriggerDown) {
                self.keyboardTriggerDown = YES;
                Emit(@"keyboard_capture_cancel", @{});
            }
            return YES;
        }
        if (type == kCGEventKeyUp) {
            BOOL consumeRelease = self.keyboardTriggerDown;
            self.keyboardTriggerDown = NO;
            return consumeRelease;
        }
        return NO;
    }
    if (!JSONBool(self.keyboardConfig, @"enabled", NO)) return NO;
    BOOL passThrough = JSONBool(self.keyboardConfig, @"passThrough", NO);
    NSString *key = JSONString(self.keyboardConfig, @"key") ?: @"Fn";
    uint16_t code = [self keyCodeForName:key];
    if (code == UINT16_MAX) return NO;
    if ([self isModifierTriggerKey:key]) {
        BOOL isScrollOrGesture = (type == kCGEventScrollWheel)
            || (type == (CGEventType)29)
            || (type == (CGEventType)30)
            || (type == (CGEventType)32);
        if (isScrollOrGesture) {
            self.lastScrollOrGestureTime = NSProcessInfo.processInfo.systemUptime;
        }
        BOOL isChordInterrupter = isScrollOrGesture
            || (type == kCGEventLeftMouseDown)
            || (type == kCGEventRightMouseDown)
            || (type == kCGEventOtherMouseDown)
            || (type == kCGEventKeyDown && eventKeyCode != code)
            || (type == kCGEventFlagsChanged && eventKeyCode != code);
        if (isChordInterrupter) {
            if (self.modifierTriggerPending || self.keyboardTriggerDown || self.keyboardModifierState.down) {
                self.modifierChording = YES;
                self.modifierTriggerPending = NO;
                self.modifierTriggerGeneration++;
                if (self.keyboardTriggerDown) {
                    self.keyboardTriggerDown = NO;
                    Emit(@"keyboard_cancel_session", @{});
                }
            }
            return NO;
        }
        if (eventKeyCode != code) return NO;
        KKModifierEvent edgeEvent;
        if (type == kCGEventFlagsChanged) edgeEvent = KKFlagsChanged;
        else if (type == kCGEventKeyDown) edgeEvent = KKKeyDown;
        else if (type == kCGEventKeyUp) edgeEvent = KKKeyUp;
        else return NO;
        KKModifierState modifierState = self.keyboardModifierState;
        CGEventFlags eventFlags = CGEventGetFlags(event);
        KKModifierEdge edge = KKModifierObserve(&modifierState, code, eventKeyCode, edgeEvent,
            eventFlags, false,
            CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) != 0);
        self.keyboardModifierState = modifierState;
        if (edge == KKModifierNone) return passThrough ? NO : self.keyboardTriggerDown;
        if (edge == KKModifierUp) {
            self.modifierTriggerGeneration++;
            if (self.modifierChording) {
                self.modifierChording = NO;
                self.modifierTriggerPending = NO;
                self.keyboardTriggerDown = NO;
                return NO;
            }
            if (self.modifierTriggerPending) {
                self.modifierTriggerPending = NO;
                // Ignore trailing modifier tap immediately after a scroll/pinch burst.
                if (NSProcessInfo.processInfo.systemUptime - self.lastScrollOrGestureTime < 0.45) {
                    return NO;
                }
                Emit(@"keyboard_trigger_down", @{@"passThrough": @(passThrough)});
                Emit(@"keyboard_trigger_up", @{@"passThrough": @(passThrough)});
                return !passThrough;
            }
            BOOL wasDown = self.keyboardTriggerDown;
            if (wasDown) Emit(@"keyboard_trigger_up", @{@"passThrough": @(passThrough)});
            self.keyboardTriggerDown = NO;
            return wasDown && !passThrough;
        }
        // Modifier down: ignore if inside a recent scroll/pinch-zoom burst (e.g. UU Remote).
        if (NSProcessInfo.processInfo.systemUptime - self.lastScrollOrGestureTime < 0.45) {
            self.modifierChording = YES;
            self.modifierTriggerPending = NO;
            return NO;
        }
        // Check if another modifier is already held (chord)
        uint64_t ownAggregate = 0, ownSide = 0, ownGroup = 0;
        KKModifierMasks(code, &ownAggregate, &ownSide, &ownGroup);
        CGEventFlags allKnownModifiers = kCGEventFlagMaskControl | kCGEventFlagMaskShift
            | kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn;
        if ((eventFlags & (allKnownModifiers & ~ownAggregate)) != 0) {
            self.modifierChording = YES;
            self.modifierTriggerPending = NO;
            return NO;
        }
        // Defer emitting keyboard_trigger_down briefly (220ms) so chords like
        // Control+ScrollWheel (UU Remote pinch-to-zoom) or Control+C never wake the mic.
        self.modifierChording = NO;
        self.modifierTriggerPending = YES;
        NSUInteger generation = ++self.modifierTriggerGeneration;
        __weak RemoteHelper *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(220 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            RemoteHelper *helper = weakSelf;
            if (!helper || helper.stopped || !helper.modifierTriggerPending || helper.modifierTriggerGeneration != generation) return;
            helper.modifierTriggerPending = NO;
            helper.keyboardTriggerDown = YES;
            Emit(@"keyboard_trigger_down", @{@"passThrough": @(passThrough)});
        });
        return !passThrough;
    }
    if (eventKeyCode != code) return NO;
    if (type == kCGEventKeyUp) {
        BOOL wasDown = self.keyboardTriggerDown;
        if (wasDown) Emit(@"keyboard_trigger_up", @{@"passThrough": @(passThrough)});
        self.keyboardTriggerDown = NO;
        return wasDown && !passThrough;
    }
    if (type != kCGEventKeyDown) return NO;
    NSArray<NSString *> *modifiers = JSONStringArray(self.keyboardConfig, @"modifiers");
    CGEventFlags expected = [self flagsForModifiers:modifiers];
    CGEventFlags actual = CGEventGetFlags(event);
    if (expected != 0 && (actual & expected) != expected) return NO;
    if (self.keyboardTriggerDown) return !passThrough;
    self.keyboardTriggerDown = YES;
    Emit(@"keyboard_trigger_down", @{@"passThrough": @(passThrough)});
    return !passThrough;
}

- (void)postKeyCode:(uint16_t)keyCode keyDown:(BOOL)down flags:(CGEventFlags)flags {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self && self.onPostKeyCode) {
        self.onPostKeyCode(keyCode, down, flags);
        return;
    }
#endif
    CGEventRef event = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)keyCode, down);
    if (!event) return;
    CGEventSetFlags(event, flags);
    CGEventSetIntegerValueField(event, kCGEventSourceUserData, kSyntheticKeyMarker);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
}

- (void)postKeyCode:(uint16_t)keyCode modifiers:(NSArray<NSString *> *)modifiers {
    CGEventFlags flags = [self flagsForModifiers:modifiers];
    for (NSNumber *down in @[@YES, @NO]) {
        [self postKeyCode:keyCode keyDown:down.boolValue flags:flags];
    }
}

- (void)postKeyCodeWithoutText:(uint16_t)keyCode keyDown:(BOOL)down flags:(CGEventFlags)flags {
    CGEventRef event = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)keyCode, down);
    if (!event) return;
    CGEventSetFlags(event, flags);
    // Keep the physical keycode and modifier state for shortcut matching, but
    // explicitly clear translated text on the printable L down/up events.
    CGEventKeyboardSetUnicodeString(event, 0, NULL);
    CGEventSetIntegerValueField(event, kCGEventSourceUserData, kSyntheticKeyMarker);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
}

- (void)postOptionLShortcutWithoutText {
    CGEventFlags optionFlags = kCGEventFlagMaskAlternate;

    // Reproduce the same state transitions as a physical Option+L chord. Merely
    // setting the Option flag on L does not send an Option key-down/up event,
    // which can make some app frameworks treat L as ordinary text instead of
    // dispatching the registered shortcut.
    [self postKeyCode:0x3A keyDown:YES flags:optionFlags];
    [self postKeyCodeWithoutText:0x25 keyDown:YES flags:optionFlags];
    [self postKeyCodeWithoutText:0x25 keyDown:NO flags:optionFlags];
    [self postKeyCode:0x3A keyDown:NO flags:0];
}

- (BOOL)postUnicodeChunk:(NSString *)chunk {
    if (chunk.length == 0) return YES;
    if (chunk.length > 16) return NO;
    CGEventRef keyDown = CGEventCreateKeyboardEvent(NULL, 0, true);
    CGEventRef keyUp = CGEventCreateKeyboardEvent(NULL, 0, false);
    if (!keyDown || !keyUp) {
        if (keyDown) CFRelease(keyDown);
        if (keyUp) CFRelease(keyUp);
        return NO;
    }
    UniChar unicodeUnits[16];
    [chunk getCharacters:unicodeUnits range:NSMakeRange(0, chunk.length)];
    CGEventKeyboardSetUnicodeString(keyDown, (UniCharCount)chunk.length, unicodeUnits);
    CGEventSetIntegerValueField(keyDown, kCGEventSourceUserData, kSyntheticKeyMarker);
    CGEventSetIntegerValueField(keyUp, kCGEventSourceUserData, kSyntheticKeyMarker);
    CGEventPost(kCGHIDEventTap, keyDown);
    CGEventPost(kCGHIDEventTap, keyUp);
    CFRelease(keyDown);
    CFRelease(keyUp);
    return YES;
}

- (BOOL)resolvePrintableASCIICharacter:(UniChar)character
                                layout:(const UCKeyboardLayout *)layout
                               keyCode:(uint16_t *)keyCode
                                 flags:(CGEventFlags *)flags {
    const struct {
        UInt32 carbonModifiers;
        CGEventFlags eventFlags;
    } modifierSets[] = {
        {0, 0},
        {(UInt32)((shiftKey >> 8) & 0xFF), kCGEventFlagMaskShift},
        {(UInt32)((optionKey >> 8) & 0xFF), kCGEventFlagMaskAlternate},
        {(UInt32)(((shiftKey | optionKey) >> 8) & 0xFF), kCGEventFlagMaskShift | kCGEventFlagMaskAlternate}
    };

    for (NSUInteger modifierIndex = 0; modifierIndex < sizeof(modifierSets) / sizeof(modifierSets[0]); modifierIndex++) {
        for (UInt16 candidate = 0; candidate < 128; candidate++) {
            UInt32 deadKeyState = 0;
            UniChar translated[8] = {0};
            UniCharCount translatedLength = 0;
            OSStatus status = UCKeyTranslate(
                layout,
                candidate,
                kUCKeyActionDown,
                modifierSets[modifierIndex].carbonModifiers,
                LMGetKbdType(),
                0,
                &deadKeyState,
                sizeof(translated) / sizeof(translated[0]),
                &translatedLength,
                translated
            );
            if (status != noErr || deadKeyState != 0 || translatedLength != 1 || translated[0] != character) continue;
            if (keyCode) *keyCode = candidate;
            if (flags) *flags = modifierSets[modifierIndex].eventFlags;
            return YES;
        }
    }
    return NO;
}

- (NSArray<NSDictionary *> *)physicalKeyStrokesForASCIIText:(NSString *)text {
    TISInputSourceRef inputSource = TISCopyCurrentKeyboardLayoutInputSource();
    if (!inputSource) return nil;
    CFDataRef layoutData = (CFDataRef)TISGetInputSourceProperty(inputSource, kTISPropertyUnicodeKeyLayoutData);
    if (!layoutData || CFDataGetLength(layoutData) < (CFIndex)sizeof(UCKeyboardLayout)) {
        CFRelease(inputSource);
        return nil;
    }
    const UCKeyboardLayout *layout = (const UCKeyboardLayout *)CFDataGetBytePtr(layoutData);
    if (!layout) {
        CFRelease(inputSource);
        return nil;
    }

    NSMutableArray<NSDictionary *> *strokes = [NSMutableArray arrayWithCapacity:text.length];
    for (NSUInteger index = 0; index < text.length; index++) {
        UniChar character = [text characterAtIndex:index];
        if (character < 0x20 || character > 0x7E) {
            CFRelease(inputSource);
            return nil;
        }
        uint16_t keyCode = 0;
        CGEventFlags flags = 0;
        if (![self resolvePrintableASCIICharacter:character layout:layout keyCode:&keyCode flags:&flags]) {
            CFRelease(inputSource);
            return nil;
        }
        [strokes addObject:@{@"keyCode": @(keyCode), @"flags": @(flags)}];
    }
    CFRelease(inputSource);
    return strokes;
}

- (void)postPhysicalKeyStroke:(NSDictionary *)stroke {
    uint16_t keyCode = [stroke[@"keyCode"] unsignedShortValue];
    CGEventFlags flags = [stroke[@"flags"] unsignedLongLongValue];
    BOOL shift = (flags & kCGEventFlagMaskShift) != 0;
    BOOL option = (flags & kCGEventFlagMaskAlternate) != 0;

    if (shift) [self postKeyCode:0x38 keyDown:YES flags:kCGEventFlagMaskShift];
    if (option) [self postKeyCode:0x3A keyDown:YES flags:(shift ? kCGEventFlagMaskShift : 0) | kCGEventFlagMaskAlternate];
    [self postKeyCode:keyCode keyDown:YES flags:flags];
    [self postKeyCode:keyCode keyDown:NO flags:flags];
    if (option) [self postKeyCode:0x3A keyDown:NO flags:shift ? kCGEventFlagMaskShift : 0];
    if (shift) [self postKeyCode:0x38 keyDown:NO flags:0];
}

- (void)postPhysicalKeyStrokes:(NSArray<NSDictionary *> *)strokes
                         index:(NSUInteger)index
                    completion:(void (^)(BOOL ok))completion {
    if (self.stopped) {
        if (completion) completion(NO);
        return;
    }
    if (index >= strokes.count) {
        if (completion) completion(YES);
        return;
    }
    [self postPhysicalKeyStroke:strokes[index]];
    if (index + 1 >= strokes.count) {
        if (completion) completion(YES);
        return;
    }
    __weak RemoteHelper *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) {
            if (completion) completion(NO);
            return;
        }
        [helper postPhysicalKeyStrokes:strokes index:index + 1 completion:completion];
    });
}

- (BOOL)validateSingleLineText:(NSString *)text {
    if (text.length == 0) {
        Emit(@"action_error", @{@"message": @"此按键没有设置要输入的字符串。"});
        return NO;
    }
    NSMutableCharacterSet *lineOrControlCharacters = [[NSCharacterSet controlCharacterSet] mutableCopy];
    [lineOrControlCharacters formUnionWithCharacterSet:[NSCharacterSet newlineCharacterSet]];
    if (text.length > 128 || [text rangeOfCharacterFromSet:lineOrControlCharacters].location != NSNotFound) {
        Emit(@"action_error", @{@"message": @"字符串最多 128 个字符，且不能包含换行或控制字符。"});
        return NO;
    }
    return YES;
}

- (BOOL)postUnicodeChunks:(NSString *)text {
    NSUInteger offset = 0;
    while (offset < text.length) {
        NSUInteger chunkLength = MIN((NSUInteger)16, text.length - offset);
        if (offset + chunkLength < text.length) {
            unichar last = [text characterAtIndex:offset + chunkLength - 1];
            unichar next = [text characterAtIndex:offset + chunkLength];
            BOOL splitsSurrogatePair = last >= 0xD800 && last <= 0xDBFF && next >= 0xDC00 && next <= 0xDFFF;
            if (splitsSurrogatePair) chunkLength--;
        }
        if (chunkLength == 0) return NO;
        NSString *chunk = [text substringWithRange:NSMakeRange(offset, chunkLength)];
        if (![self postUnicodeChunk:chunk]) {
            return NO;
        }
        offset += chunkLength;
    }
    return YES;
}

- (void)postUnicodeText:(NSString *)text completion:(void (^)(BOOL ok))completion {
    NSArray<NSDictionary *> *physicalStrokes = [self physicalKeyStrokesForASCIIText:text];
    if (physicalStrokes) {
        [self postPhysicalKeyStrokes:physicalStrokes index:0 completion:completion];
        return;
    }
    BOOL ok = [self postUnicodeChunks:text];
    if (completion) completion(ok);
}

- (void)postStringOnly:(NSString *)text {
    if (![self validateSingleLineText:text]) return;
    __weak RemoteHelper *weakSelf = self;
    [self postUnicodeText:text completion:^(BOOL ok) {
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) return;
        if (!ok) {
            Emit(@"action_error", @{@"message": @"无法发送输入字符串。"});
            return;
        }
        Emit(@"action_done", @{});
    }];
}

- (void)postStringAndEnter:(NSString *)text {
    if (![self validateSingleLineText:text]) return;
    __weak RemoteHelper *weakSelf = self;
    [self postUnicodeText:text completion:^(BOOL ok) {
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) return;
        if (!ok) {
            Emit(@"action_error", @{@"message": @"无法发送输入字符串。"});
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(50 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            RemoteHelper *inner = weakSelf;
            if (!inner || inner.stopped) return;
            [inner postKeyCode:0x24 modifiers:@[]];
            Emit(@"action_done", @{});
        });
    }];
}

- (void)releaseAllHeldPassthroughKeys {
    if (self.heldPassthroughKeyCodes.count == 0) return;
    NSArray<NSNumber *> *keys = [self.heldPassthroughKeyCodes allObjects];
    [self.heldPassthroughKeyCodes removeAllObjects];
    for (NSNumber *keyNum in keys) {
        [self postKeyCode:keyNum.unsignedShortValue keyDown:NO flags:0];
    }
}

- (void)restartAppSwitcherTimeout {
    NSUInteger generation = ++self.appSwitcherGeneration;
    __weak RemoteHelper *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped || !helper.appSwitcherActive || helper.appSwitcherGeneration != generation) return;
        [helper finishAppSwitcher:NO];
    });
}

- (void)beginAppSwitcherWithDirection:(NSInteger)direction {
    if (self.appSwitcherActive) return;
    self.appSwitcherActive = YES;
    self.appSwitcherEscapeDown = NO;
    [self restartKeyboardTap];
    [self postKeyCode:0x37 keyDown:YES flags:kCGEventFlagMaskCommand];
    self.appSwitcherCommandDown = YES;
    NSArray<NSString *> *modifiers = direction < 0 ? @[@"command", @"shift"] : @[@"command"];
    [self postKeyCode:0x30 modifiers:modifiers];
    Emit(@"app_switcher_state", @{@"active": @YES, @"escapeCancelAvailable": @(self.eventTap != NULL)});
    [self restartAppSwitcherTimeout];
}

- (void)beginAppSwitcher {
    [self beginAppSwitcherWithDirection:0];
}

- (BOOL)isEscapeKeyPhysicallyHeld {
    // IMPORTANT: Never query CGEventSourceKeyState(..., 0x35) here. When
    // finishAppSwitcher:NO posts synthetic Cmd+Escape, WindowServer swallowing
    // the immediate Escape KeyUp leaves CGEventSourceKeyState stuck at 1, which
    // would falsely look like a physical hold and suppress our cleanup KeyUp.
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self) {
        return (self.testEscapePhysicallyHeld || self.physicalEscapeDown) && !self.appSwitcherEscapeDown;
    }
#endif
    return self.physicalEscapeDown && !self.appSwitcherEscapeDown;
}

- (BOOL)isEscapeKeyStuckInSystem {
#ifdef KKMIC_HELPER_TESTING
    if (gTestingHelper == self) {
        return self.testEscapeStuckInSystem;
    }
#endif
    return CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, kEscapeKeyCode)
        || CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, kEscapeKeyCode);
}

- (void)clearStuckSyntheticEscapeIfNeeded {
    if (self.stopped || self.appSwitcherActive || [self isEscapeKeyPhysicallyHeld]) return;
    if (![self isEscapeKeyStuckInSystem]) return;
    [self postKeyCode:kEscapeKeyCode keyDown:NO flags:0];
}

- (void)scheduleAppSwitcherEscapeReleaseForGeneration:(NSUInteger)generation attempt:(NSUInteger)attempt {
    NSTimeInterval delay = self.appSwitcherEscapeReleaseDelaySeconds > 0
        ? self.appSwitcherEscapeReleaseDelaySeconds
        : 0.040;
    __weak RemoteHelper *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped || helper.appSwitcherActive || helper.appSwitcherGeneration != generation) return;
        if ([helper isEscapeKeyPhysicallyHeld]) return;
        if (attempt > 0 && ![helper isEscapeKeyStuckInSystem]) return;
        [helper postKeyCode:kEscapeKeyCode keyDown:NO flags:0];
        if (attempt < 2) {
            [helper scheduleAppSwitcherEscapeReleaseForGeneration:generation attempt:attempt + 1];
        }
    });
}

- (void)finishAppSwitcher:(BOOL)commit {
    if (!self.appSwitcherActive) return;
    if (!commit) [self postKeyCode:kEscapeKeyCode modifiers:@[@"command"]];
    if (self.appSwitcherCommandDown) {
        [self postKeyCode:0x37 keyDown:NO flags:0];
        self.appSwitcherCommandDown = NO;
    }
    self.appSwitcherActive = NO;
    NSUInteger generation = ++self.appSwitcherGeneration;
    Emit(@"app_switcher_state", @{@"active": @NO, @"escapeCancelAvailable": @NO});
    if (!commit && !self.stopped) {
        // When Dock exits App Switcher special-key mode on Cmd+Escape KeyDown,
        // WindowServer swallows the immediate Escape KeyUp before session-level
        // CGEventTaps see it, leaving Escape stuck in both CGEventSourceKeyState
        // and third-party key monitors (such as Vokie's key_monitor.node). Post
        // a trailing Escape KeyUp once special-key mode teardown completes, and
        // verify system Escape state settles back to 0.
        [self scheduleAppSwitcherEscapeReleaseForGeneration:generation attempt:0];
    }
    if (!self.stopped) {
        __weak RemoteHelper *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            RemoteHelper *helper = weakSelf;
            if (helper && !helper.stopped) [helper restartKeyboardTap];
        });
    }
}

- (void)postTarget:(NSString *)target {
    if ([target isEqualToString:@"appSwitcher"]) {
        [self beginAppSwitcher];
        return;
    }
    if ([target isEqualToString:@"appSwitcherLeft"] || [target isEqualToString:@"appSwitcherRight"]) {
        if (!self.appSwitcherActive) {
            [self beginAppSwitcherWithDirection:[target isEqualToString:@"appSwitcherLeft"] ? -1 : 1];
        } else {
            uint16_t keyCode = [target isEqualToString:@"appSwitcherLeft"] ? 0x7B : 0x7C;
            [self postKeyCode:keyCode modifiers:@[@"command"]];
            [self restartAppSwitcherTimeout];
        }
        return;
    }
    if (self.appSwitcherActive && [target isEqualToString:@"arrowLeft"]) {
        [self postKeyCode:0x7B modifiers:@[@"command"]];
        [self restartAppSwitcherTimeout];
        return;
    }
    if (self.appSwitcherActive && [target isEqualToString:@"arrowRight"]) {
        [self postKeyCode:0x7C modifiers:@[@"command"]];
        [self restartAppSwitcherTimeout];
        return;
    }
    if (self.appSwitcherActive) return;
    BOOL focusMainChatAfterLaunch = [target hasPrefix:@"openAppFocus:"];
    if (focusMainChatAfterLaunch || [target hasPrefix:@"openApp:"]) {
        NSString *prefix = focusMainChatAfterLaunch ? @"openAppFocus:" : @"openApp:";
        NSString *bundleId = [[target substringFromIndex:prefix.length]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (bundleId.length == 0 || bundleId.length > 255 ||
            [bundleId rangeOfString:@"[^A-Za-z0-9._-]" options:NSRegularExpressionSearch].location != NSNotFound) {
            Emit(@"action_error", @{@"message": @"应用标识无效。"});
            return;
        }
        NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
        NSRunningApplication *frontmost = workspace.frontmostApplication;
        if (focusMainChatAfterLaunch && [frontmost.bundleIdentifier isEqualToString:bundleId]) {
            pid_t pid = frontmost.processIdentifier;
            __weak RemoteHelper *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                RemoteHelper *helper = weakSelf;
                if (!helper || helper.stopped) return;
                [helper attemptAXFocusForApplicationWithBundleId:bundleId pid:pid axAttempt:0];
            });
            return;
        }
        NSURL *appURL = [workspace URLForApplicationWithBundleIdentifier:bundleId];
        if (!appURL) {
            Emit(@"action_error", @{@"message": [NSString stringWithFormat:@"找不到应用 %@。请重新选择应用。", bundleId]});
            return;
        }
        NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
        configuration.activates = YES;
        __weak RemoteHelper *weakSelf = self;
        [workspace openApplicationAtURL:appURL configuration:configuration completionHandler:^(NSRunningApplication *application, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                RemoteHelper *helper = weakSelf;
                if (!helper || helper.stopped) return;
                if (error) {
                    Emit(@"action_error", @{@"message": [NSString stringWithFormat:@"打开应用失败：%@", error.localizedDescription ?: bundleId]});
                } else if (focusMainChatAfterLaunch) {
                    [helper focusApplicationInputWhenFrontmost:bundleId attempt:0];
                } else {
                    Emit(@"action_done", @{});
                }
            });
        }];
        return;
    }
    if ([target isEqualToString:@"focusInput"]) {
        if (!AXIsProcessTrusted()) {
            Emit(@"action_error", @{@"message": @"定位输入框需要辅助功能权限。"});
            return;
        }
        NSRunningApplication *frontmost = [NSWorkspace sharedWorkspace].frontmostApplication;
        pid_t pid = frontmost.processIdentifier;
        if (pid <= 0) {
            Emit(@"action_error", @{@"message": @"未找到前台应用。"});
            return;
        }
        __weak RemoteHelper *weakSelf = self;
        [self focusInputElementInApplication:pid completion:^(BOOL focused) {
            RemoteHelper *helper = weakSelf;
            if (!helper || helper.stopped) return;
            if (focused) {
                Emit(@"action_done", @{@"message": @"已定位到输入框。"});
                return;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                RemoteHelper *inner = weakSelf;
                if (!inner || inner.stopped) return;
                NSRunningApplication *currentFrontmost = [NSWorkspace sharedWorkspace].frontmostApplication;
                pid_t retryPid = currentFrontmost.processIdentifier > 0 ? currentFrontmost.processIdentifier : pid;
                [inner focusInputElementInApplication:retryPid completion:^(BOOL retryFocused) {
                    RemoteHelper *finalHelper = weakSelf;
                    if (!finalHelper || finalHelper.stopped) return;
                    if (retryFocused) {
                        Emit(@"action_done", @{@"message": @"已定位到输入框。"});
                    } else {
                        Emit(@"action_error", @{@"message": @"未在当前应用找到可聚焦的输入框。"});
                    }
                }];
            });
        }];
        return;
    }
    if ([target hasPrefix:@"openURL:"]) {
        NSString *rawURL = [[target substringFromIndex:@"openURL:".length]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSURL *url = rawURL.length > 0 ? [NSURL URLWithString:rawURL] : nil;
        NSString *scheme = url.scheme.lowercaseString;
        static NSSet<NSString *> *blockedSchemes;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            blockedSchemes = [NSSet setWithArray:@[
                @"file", @"javascript", @"data", @"smb", @"afp", @"nfs", @"vnc", @"ssh"
            ]];
        });
        if (!url || scheme.length == 0 || url.isFileURL || [blockedSchemes containsObject:scheme]) {
            Emit(@"action_error", @{@"message": [NSString stringWithFormat:@"网址格式无效或不被允许：%@", rawURL.length > 0 ? rawURL : @"(空)"]});
            return;
        }
        if (![[NSWorkspace sharedWorkspace] openURL:url]) {
            Emit(@"action_error", @{@"message": [NSString stringWithFormat:@"无法打开链接：%@", rawURL]});
        } else {
            Emit(@"action_done", @{});
        }
        return;
    }
    if ([target isEqualToString:@"missionControl"]) {
        NSURL *url = [NSURL fileURLWithPath:@"/System/Applications/Mission Control.app" isDirectory:YES];
        NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
        configuration.activates = YES;
        __weak RemoteHelper *weakSelf = self;
        [[NSWorkspace sharedWorkspace] openApplicationAtURL:url configuration:configuration completionHandler:^(NSRunningApplication *application, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                RemoteHelper *helper = weakSelf;
                if (!helper || helper.stopped) return;
                if (error) {
                    Emit(@"action_error", @{@"message": [NSString stringWithFormat:@"无法打开调度中心：%@", error.localizedDescription ?: @"未知错误"]});
                } else {
                    Emit(@"action_done", @{});
                }
            });
        }];
        return;
    }
    if ([target isEqualToString:@"notificationCenter"]) {
        if ([self triggerNotificationCenterViaAccessibility]) {
            Emit(@"action_done", @{});
        } else {
            NSString *msg = AXIsProcessTrusted()
                ? @"无法打开通知中心。"
                : @"打开通知中心需要辅助功能权限。";
            Emit(@"action_error", @{@"message": msg});
        }
        return;
    }
    if ([target isEqualToString:@"scrollUp"] || [target isEqualToString:@"scrollDown"]) {
        BOOL isUp = [target isEqualToString:@"scrollUp"];
        CGEventRef scrollEvent = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, isUp ? 260 : -260);
        if (scrollEvent) {
            CGEventSetIntegerValueField(scrollEvent, kCGEventSourceUserData, kSyntheticKeyMarker);
            CGEventPost(kCGHIDEventTap, scrollEvent);
            CFRelease(scrollEvent);
        }
        return;
    }
    if ([target isEqualToString:@"contextMenu"]) {
        [self triggerContextMenuAction];
        return;
    }
    if ([target hasPrefix:@"openFile:"]) {
        NSString *rawPath = [target substringFromIndex:@"openFile:".length];
        if (rawPath.length == 0 ||
            ![rawPath hasPrefix:@"/"] ||
            [rawPath rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location != NSNotFound ||
            [rawPath rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].location != NSNotFound) {
            Emit(@"action_error", @{@"message": @"文件路径无效。"});
            return;
        }
        NSString *standardizedPath = [rawPath stringByStandardizingPath];
        NSString *resolvedPath = [standardizedPath stringByResolvingSymlinksInPath];
        if (resolvedPath.length == 0 || ![resolvedPath hasPrefix:@"/"]) {
            Emit(@"action_error", @{@"message": @"文件路径无效。"});
            return;
        }
        static NSSet<NSString *> *blockedExtensions;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            blockedExtensions = [NSSet setWithArray:@[@"command", @"tool", @"terminal", @"workflow"]];
        });
        if ([blockedExtensions containsObject:rawPath.pathExtension.lowercaseString] ||
            [blockedExtensions containsObject:resolvedPath.pathExtension.lowercaseString]) {
            Emit(@"action_error", @{@"message": [NSString stringWithFormat:@"不允许打开可执行脚本文件：%@", resolvedPath.lastPathComponent ?: resolvedPath]});
            return;
        }
        BOOL isDirectory = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:resolvedPath isDirectory:&isDirectory] || isDirectory) {
            Emit(@"action_error", @{@"message": [NSString stringWithFormat:@"文件不存在或不是文件：%@", resolvedPath.lastPathComponent ?: resolvedPath]});
            return;
        }
        NSURL *url = [NSURL fileURLWithPath:resolvedPath];
        if (![[NSWorkspace sharedWorkspace] openURL:url]) {
            Emit(@"action_error", @{@"message": [NSString stringWithFormat:@"无法打开文件：%@", resolvedPath.lastPathComponent ?: resolvedPath]});
        } else Emit(@"action_done", @{});
        return;
    }
    if ([target hasPrefix:@"key:"]) {
        uint16_t keyCode = [self keyCodeForName:[target substringFromIndex:4]];
        if (keyCode != UINT16_MAX) [self postKeyCode:keyCode modifiers:@[]];
        return;
    }
    if ([target hasPrefix:@"shortcut:"]) {
        NSArray<NSString *> *parts = [target componentsSeparatedByString:@":"];
        if (parts.count == 3) {
            uint16_t keyCode = [self keyCodeForName:parts[2]];
            NSArray<NSString *> *modifiers = [parts[1] isEqualToString:@"none"]
                ? @[] : [parts[1] componentsSeparatedByString:@"+"];
            if (keyCode != UINT16_MAX) [self postKeyCode:keyCode modifiers:modifiers];
        }
        return;
    }
    static NSDictionary<NSString *, NSArray *> *targets;
    static NSDictionary<NSString *, NSNumber *> *systemKeys;
    static dispatch_once_t targetTablesOnce;
    dispatch_once(&targetTablesOnce, ^{
        targets = @{
            @"arrowUp": @[@0x7E, @[]], @"arrowDown": @[@0x7D, @[]],
            @"arrowLeft": @[@0x7B, @[]], @"arrowRight": @[@0x7C, @[]],
            @"return": @[@0x24, @[]], @"escape": @[@(kEscapeKeyCode), @[]],
            @"delete": @[@0x33, @[]], @"tab": @[@0x30, @[]], @"space": @[@0x31, @[]],
            @"home": @[@0x73, @[]], @"end": @[@0x77, @[]], @"pageUp": @[@0x74, @[]],
            @"pageDown": @[@0x79, @[]], @"showDesktop": @[@0x67, @[@"fn"]],
            @"lockScreen": @[@0x0C, @[@"control", @"command"]],
            @"commandSpace": @[@0x31, @[@"command"]], @"commandA": @[@0x00, @[@"command"]],
            @"commandC": @[@0x08, @[@"command"]], @"commandV": @[@0x09, @[@"command"]],
            @"commandZ": @[@0x06, @[@"command"]], @"commandS": @[@0x01, @[@"command"]],
            @"commandW": @[@0x0D, @[@"command"]], @"commandQ": @[@0x0C, @[@"command"]],
            @"commandReturn": @[@0x24, @[@"command"]],
            @"shiftReturn": @[@0x24, @[@"shift"]],
            @"commandX": @[@0x07, @[@"command"]],
            @"commandShiftZ": @[@0x06, @[@"command", @"shift"]],
            @"commandBackspace": @[@0x33, @[@"command"]],
            @"commandF": @[@0x03, @[@"command"]],
            @"commandR": @[@0x0F, @[@"command"]],
            @"commandM": @[@0x2E, @[@"command"]],
            @"forwardDelete": @[@0x75, @[]],
            @"nextTab": @[@0x30, @[@"control"]],
            @"previousTab": @[@0x30, @[@"control", @"shift"]],
            @"spaceLeft": @[@0x7B, @[@"control"]],
            @"spaceRight": @[@0x7C, @[@"control"]],
            @"screenshot": @[@0x15, @[@"command", @"shift"]],
            @"F1": @[@0x7A, @[]], @"F2": @[@0x78, @[]], @"F3": @[@0x63, @[]],
            @"F4": @[@0x76, @[]], @"F5": @[@0x60, @[]], @"F6": @[@0x61, @[]],
            @"F7": @[@0x62, @[]], @"F8": @[@0x64, @[]], @"F9": @[@0x65, @[]],
            @"F10": @[@0x6D, @[]], @"F11": @[@0x67, @[]], @"F12": @[@0x6F, @[]]
        };
        systemKeys = @{
            @"volumeUp": @0,
            @"volumeDown": @1,
            @"brightnessUp": @2,
            @"brightnessDown": @3,
            @"mute": @7,
            @"playPause": @16,
            @"nextTrack": @19,
            @"previousTrack": @20
        };
    });
    NSArray *item = targets[target];
    if (item.count == 2) {
        [self postKeyCode:[item[0] unsignedShortValue] modifiers:item[1]];
        return;
    }
    NSNumber *systemKey = systemKeys[target];
    if (systemKey) {
        int32_t key = systemKey.intValue;
        int32_t states[] = {0xA, 0xB};
        for (NSUInteger i = 0; i < 2; i++) {
            int32_t state = states[i];
            int data1 = (key << 16) | (state << 8);
            NSEvent *event = [NSEvent otherEventWithType:NSEventTypeSystemDefined
                location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                subtype:8 data1:data1 data2:-1];
            CGEventRef cgEvent = event.CGEvent;
            if (cgEvent) CGEventPost(kCGHIDEventTap, cgEvent);
        }
    }
}

static NSString *AXCopyStringAttribute(AXUIElementRef element, CFStringRef attribute) {
    if (!element) return nil;
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, attribute, &value) != kAXErrorSuccess || !value) {
        return nil;
    }
    id bridged = CFBridgingRelease(value);
    return [bridged isKindOfClass:[NSString class]] ? (NSString *)bridged : nil;
}

static BOOL AXCopyBoolAttribute(AXUIElementRef element, CFStringRef attribute, BOOL defaultValue) {
    if (!element) return defaultValue;
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, attribute, &value) != kAXErrorSuccess || !value) {
        return defaultValue;
    }
    id bridged = CFBridgingRelease(value);
    if ([bridged respondsToSelector:@selector(boolValue)]) {
        return [bridged boolValue];
    }
    return defaultValue;
}

static BOOL AXCopySizeAttribute(AXUIElementRef element, CGSize *sizeOut) {
    if (!element || !sizeOut) return NO;
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, kAXSizeAttribute, &value) != kAXErrorSuccess || !value) {
        return NO;
    }
    BOOL ok = NO;
    if (CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetType((AXValueRef)value) == kAXValueCGSizeType) {
        ok = AXValueGetValue((AXValueRef)value, kAXValueCGSizeType, sizeOut);
    }
    CFRelease(value);
    return ok;
}

static BOOL AXCopyPositionAttribute(AXUIElementRef element, CGPoint *pointOut) {
    if (!element || !pointOut) return NO;
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, kAXPositionAttribute, &value) != kAXErrorSuccess || !value) {
        return NO;
    }
    BOOL ok = NO;
    if (CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetType((AXValueRef)value) == kAXValueCGPointType) {
        ok = AXValueGetValue((AXValueRef)value, kAXValueCGPointType, pointOut);
    }
    CFRelease(value);
    return ok;
}

static BOOL AXElementIsEditableAttribute(AXUIElementRef element) {
    if (AXCopyBoolAttribute(element, CFSTR("AXEditable"), NO)) return YES;
    if (AXCopyBoolAttribute(element, kAXIsEditableAttribute, NO)) return YES;
    return NO;
}

static BOOL AXElementIsSecureTextField(NSString *role, NSString *subrole) {
    NSString *secureSubrole = (__bridge NSString *)kAXSecureTextFieldSubrole;
    return [role isEqualToString:secureSubrole] || [subrole isEqualToString:secureSubrole];
}

static BOOL AXElementIsEnabledEditableText(AXUIElementRef element) {
    if (!element) return NO;
    NSString *role = AXCopyStringAttribute(element, kAXRoleAttribute);
    NSString *subrole = AXCopyStringAttribute(element, kAXSubroleAttribute);
    if (AXElementIsSecureTextField(role, subrole)) return NO;
    if (!AXCopyBoolAttribute(element, kAXEnabledAttribute, YES)) return NO;
    if (AXCopyBoolAttribute(element, CFSTR("AXHidden"), NO)) return NO;
    BOOL isEditableRole =
        [role isEqualToString:(__bridge NSString *)kAXTextAreaRole] ||
        [role isEqualToString:(__bridge NSString *)kAXTextFieldRole] ||
        [role isEqualToString:(__bridge NSString *)kAXComboBoxRole] ||
        [role isEqualToString:(__bridge NSString *)kAXSearchFieldSubrole] ||
        [subrole isEqualToString:(__bridge NSString *)kAXSearchFieldSubrole];
    return isEditableRole || AXElementIsEditableAttribute(element);
}

static BOOL AXElementIsFocusedInApp(AXUIElementRef target, AXUIElementRef appRef) {
    if (!target) return NO;
    if (AXCopyBoolAttribute(target, kAXFocusedAttribute, NO)) return YES;
    if (!appRef) return NO;
    CFTypeRef focusedRef = NULL;
    if (AXUIElementCopyAttributeValue(appRef, kAXFocusedUIElementAttribute, &focusedRef) != kAXErrorSuccess || !focusedRef) {
        return NO;
    }
    BOOL matched = NO;
    if (CFGetTypeID(focusedRef) == AXUIElementGetTypeID()) {
        if (CFEqual(focusedRef, target) || AXElementIsEnabledEditableText((AXUIElementRef)focusedRef)) {
            matched = YES;
        }
    }
    CFRelease(focusedRef);
    return matched;
}

- (BOOL)focusInputElementInApplication:(pid_t)pid {
    if (pid <= 0 || !AXIsProcessTrusted()) return NO;
    AXUIElementRef appRef = AXUIElementCreateApplication(pid);
    if (!appRef) return NO;

    static const NSTimeInterval kAXFocusBudgetSeconds = 0.250;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + kAXFocusBudgetSeconds;
    (void)AXUIElementSetMessagingTimeout(appRef, 0.15f);
    (void)AXUIElementSetAttributeValue(appRef, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
    (void)AXUIElementSetAttributeValue(appRef, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue);

    CFTypeRef focusedRef = NULL;
    if (AXUIElementCopyAttributeValue(appRef, kAXFocusedUIElementAttribute, &focusedRef) == kAXErrorSuccess && focusedRef) {
        BOOL alreadyFocusedInput = (CFGetTypeID(focusedRef) == AXUIElementGetTypeID()) &&
            AXElementIsEnabledEditableText((AXUIElementRef)focusedRef);
        CFRelease(focusedRef);
        if (alreadyFocusedInput) {
            CFRelease(appRef);
            return YES;
        }
    }

    static const NSUInteger kMaxDepth = 32;
    static const NSUInteger kMaxVisited = 1800;
    CFMutableSetRef visited = CFSetCreateMutable(kCFAllocatorDefault, 0, &kCFTypeSetCallBacks);
    NSMutableArray *queue = [NSMutableArray array];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray array];

    void (^enqueueElement)(CFTypeRef, NSUInteger) = ^(CFTypeRef candidate, NSUInteger depth) {
        if (!candidate || !visited) return;
        if (CFGetTypeID(candidate) != AXUIElementGetTypeID()) return;
        if (depth > kMaxDepth || (NSUInteger)CFSetGetCount(visited) >= kMaxVisited) return;
        if (CFSetContainsValue(visited, candidate)) return;
        CFSetAddValue(visited, candidate);
        [queue addObject:(__bridge id)candidate];
        [depths addObject:@(depth)];
    };

    CFTypeRef focusedWindow = NULL;
    if (AXUIElementCopyAttributeValue(appRef, kAXFocusedWindowAttribute, &focusedWindow) == kAXErrorSuccess && focusedWindow) {
        enqueueElement(focusedWindow, 0);
        CFRelease(focusedWindow);
    }
    CFTypeRef mainWindow = NULL;
    if (AXUIElementCopyAttributeValue(appRef, kAXMainWindowAttribute, &mainWindow) == kAXErrorSuccess && mainWindow) {
        enqueueElement(mainWindow, 0);
        CFRelease(mainWindow);
    }
    CFTypeRef windowsRef = NULL;
    if (AXUIElementCopyAttributeValue(appRef, kAXWindowsAttribute, &windowsRef) == kAXErrorSuccess && windowsRef) {
        if (CFGetTypeID(windowsRef) == CFArrayGetTypeID()) {
            CFIndex count = CFArrayGetCount((CFArrayRef)windowsRef);
            for (CFIndex i = 0; i < count; i++) {
                enqueueElement(CFArrayGetValueAtIndex((CFArrayRef)windowsRef, i), 0);
            }
        }
        CFRelease(windowsRef);
    }

    AXUIElementRef bestCandidate = NULL;
    BOOL hasBest = NO;
    double bestScore = 0.0;

    NSUInteger head = 0;
    while (head < queue.count) {
        if (NSProcessInfo.processInfo.systemUptime >= deadline) break;
        AXUIElementRef current = (__bridge AXUIElementRef)queue[head];
        NSUInteger depth = depths[head].unsignedIntegerValue;
        head++;

        NSString *role = AXCopyStringAttribute(current, kAXRoleAttribute);
        NSString *subrole = AXCopyStringAttribute(current, kAXSubroleAttribute);
        BOOL isTextArea = [role isEqualToString:(__bridge NSString *)kAXTextAreaRole];
        BOOL isTextField = [role isEqualToString:(__bridge NSString *)kAXTextFieldRole];
        BOOL isComboBox = [role isEqualToString:(__bridge NSString *)kAXComboBoxRole];
        BOOL isSearchRole = [role isEqualToString:(__bridge NSString *)kAXSearchFieldSubrole];
        BOOL isSearchSubrole = [subrole isEqualToString:(__bridge NSString *)kAXSearchFieldSubrole];
        BOOL isEditableAttr = AXElementIsEditableAttribute(current);
        BOOL matchesEditableInput = isTextArea || isTextField || isComboBox || isSearchRole || isEditableAttr;

        if (matchesEditableInput &&
            !AXElementIsSecureTextField(role, subrole) &&
            AXCopyBoolAttribute(current, kAXEnabledAttribute, YES) &&
            !AXCopyBoolAttribute(current, CFSTR("AXHidden"), NO)) {
            CGSize size = CGSizeZero;
            BOOL hasSize = AXCopySizeAttribute(current, &size);
            if (hasSize && size.width >= 48.0 && size.height >= 14.0) {
                CGPoint pos = CGPointZero;
                (void)AXCopyPositionAttribute(current, &pos);
                double score = 0.0;
                if (isTextArea) {
                    score += 1000.0;
                } else if (isTextField || isComboBox || isSearchRole) {
                    score += 200.0;
                } else if (isEditableAttr) {
                    score += 700.0;
                }
                if (isSearchRole || isSearchSubrole) {
                    score -= 300.0;
                }
                score += MIN((double)size.width, 800.0) * 0.4 + (double)pos.y * 0.25;
                if (!hasBest || score > bestScore) {
                    if (bestCandidate) CFRelease(bestCandidate);
                    bestCandidate = (AXUIElementRef)CFRetain(current);
                    bestScore = score;
                    hasBest = YES;
                }
            }
        }

        if (depth < kMaxDepth && visited &&
            (NSUInteger)CFSetGetCount(visited) < kMaxVisited &&
            NSProcessInfo.processInfo.systemUptime < deadline) {
            CFTypeRef childrenRef = NULL;
            AXError childErr = AXUIElementCopyAttributeValue(current, kAXChildrenAttribute, &childrenRef);
            if (childErr != kAXErrorSuccess || !childrenRef) {
                if (childrenRef) {
                    CFRelease(childrenRef);
                    childrenRef = NULL;
                }
                childErr = AXUIElementCopyAttributeValue(current, kAXVisibleChildrenAttribute, &childrenRef);
            }
            if (childErr == kAXErrorSuccess && childrenRef) {
                if (CFGetTypeID(childrenRef) == CFArrayGetTypeID()) {
                    CFIndex count = CFArrayGetCount((CFArrayRef)childrenRef);
                    for (CFIndex i = 0; i < count; i++) {
                        if ((NSUInteger)CFSetGetCount(visited) >= kMaxVisited) break;
                        enqueueElement(CFArrayGetValueAtIndex((CFArrayRef)childrenRef, i), depth + 1);
                    }
                }
                CFRelease(childrenRef);
            }
        }
    }

    BOOL succeeded = NO;
    if (bestCandidate) {
        AXError focusErr = AXUIElementSetAttributeValue(bestCandidate, kAXFocusedAttribute, kCFBooleanTrue);
        BOOL focused = AXElementIsFocusedInApp(bestCandidate, appRef);
        if (!focused) {
            AXError pressErr = AXUIElementPerformAction(bestCandidate, kAXPressAction);
            focused = AXElementIsFocusedInApp(bestCandidate, appRef) || (pressErr == kAXErrorSuccess);
        }
        succeeded = focused || (focusErr == kAXErrorSuccess);
        CFRelease(bestCandidate);
    }

    if (visited) CFRelease(visited);
    CFRelease(appRef);
    return succeeded;
}

- (void)focusInputElementInApplication:(pid_t)pid completion:(void (^)(BOOL focused))completion {
    if (pid <= 0 || !AXIsProcessTrusted()) {
        if (completion) completion(NO);
        return;
    }
    dispatch_queue_t queue = self.axFocusQueue ?: dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    __weak RemoteHelper *weakSelf = self;
    dispatch_async(queue, ^{
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) return;
        BOOL focused = [helper focusInputElementInApplication:pid];
        dispatch_async(dispatch_get_main_queue(), ^{
            RemoteHelper *inner = weakSelf;
            if (!inner || inner.stopped) return;
            if (completion) completion(focused);
        });
    });
}

- (void)finishOpenAppFocusFallbackForBundleId:(NSString *)bundleId {
    if (self.stopped) return;
    if ([bundleId isEqualToString:@"com.openai.chatgpt"]) {
        [self postOptionLShortcutWithoutText];
        Emit(@"action_done", @{@"message": @"已向 ChatGPT 发送 ⌥+L。"});
        return;
    }
    NSString *msg = AXIsProcessTrusted()
        ? @"已打开应用。"
        : @"已打开应用（授权辅助功能后可自动定位输入框）。";
    Emit(@"action_done", @{@"message": msg});
}

- (void)attemptAXFocusForApplicationWithBundleId:(NSString *)bundleId pid:(pid_t)pid axAttempt:(NSUInteger)axAttempt {
    if (self.stopped) return;
    if (!AXIsProcessTrusted()) {
        [self finishOpenAppFocusFallbackForBundleId:bundleId];
        return;
    }
    __weak RemoteHelper *weakSelf = self;
    [self focusInputElementInApplication:pid completion:^(BOOL focused) {
        RemoteHelper *helper = weakSelf;
        if (!helper || helper.stopped) return;
        if (focused) {
            Emit(@"action_done", @{@"message": @"已打开应用并定位输入框。"});
            return;
        }
        if (axAttempt + 1 < 6) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                RemoteHelper *inner = weakSelf;
                if (!inner || inner.stopped) return;
                NSRunningApplication *frontmost = [NSWorkspace sharedWorkspace].frontmostApplication;
                if (frontmost && ![frontmost.bundleIdentifier isEqualToString:bundleId]) {
                    Emit(@"action_done", @{@"message": @"已打开应用。"});
                    return;
                }
                pid_t targetPid = (frontmost && frontmost.processIdentifier > 0) ? frontmost.processIdentifier : pid;
                [inner attemptAXFocusForApplicationWithBundleId:bundleId pid:targetPid axAttempt:axAttempt + 1];
            });
            return;
        }
        [helper finishOpenAppFocusFallbackForBundleId:bundleId];
    }];
}

- (void)focusApplicationInputWhenFrontmost:(NSString *)bundleId attempt:(NSUInteger)attempt {
    if (self.stopped) return;
    NSRunningApplication *frontmost = [NSWorkspace sharedWorkspace].frontmostApplication;
    if (![frontmost.bundleIdentifier isEqualToString:bundleId]) {
        if (attempt < 25) {
            if (attempt == 5 || attempt == 12) {
                NSRunningApplication *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleId].firstObject;
                if (running) {
                    [running activateWithOptions:NSApplicationActivateIgnoringOtherApps];
                }
            }
            __weak RemoteHelper *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(80 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                RemoteHelper *helper = weakSelf;
                if (!helper || helper.stopped) return;
                [helper focusApplicationInputWhenFrontmost:bundleId attempt:attempt + 1];
            });
        } else {
            NSString *msg = AXIsProcessTrusted()
                ? @"已打开应用。"
                : @"已打开应用（授权辅助功能后可自动定位输入框）。";
            Emit(@"action_done", @{@"message": msg});
        }
        return;
    }
    [self attemptAXFocusForApplicationWithBundleId:bundleId pid:frontmost.processIdentifier axAttempt:0];
}

- (BOOL)triggerNotificationCenterViaAccessibility {
    if (!AXIsProcessTrusted()) return NO;
    NSArray<NSString *> *bundleIds = @[@"com.apple.controlcenter", @"com.apple.systemuiserver"];
    for (NSString *bundleId in bundleIds) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleId].firstObject;
        if (!app || app.processIdentifier <= 0) continue;
        AXUIElementRef appRef = AXUIElementCreateApplication(app.processIdentifier);
        if (!appRef) continue;

        CFTypeRef menuBarRef = NULL;
        AXError err = AXUIElementCopyAttributeValue(appRef, kAXExtrasMenuBarAttribute, &menuBarRef);
        if (err != kAXErrorSuccess || !menuBarRef) {
            if (menuBarRef) {
                CFRelease(menuBarRef);
                menuBarRef = NULL;
            }
            err = AXUIElementCopyAttributeValue(appRef, kAXMenuBarAttribute, &menuBarRef);
        }
        if (err != kAXErrorSuccess || !menuBarRef || CFGetTypeID(menuBarRef) != AXUIElementGetTypeID()) {
            if (menuBarRef) CFRelease(menuBarRef);
            CFRelease(appRef);
            continue;
        }

        CFTypeRef childrenRef = NULL;
        BOOL pressed = NO;
        if (AXUIElementCopyAttributeValue((AXUIElementRef)menuBarRef, kAXChildrenAttribute, &childrenRef) == kAXErrorSuccess &&
            childrenRef && CFGetTypeID(childrenRef) == CFArrayGetTypeID()) {
            CFIndex count = CFArrayGetCount((CFArrayRef)childrenRef);
            AXUIElementRef matchedItem = NULL;
            AXUIElementRef rightmostItem = NULL;
            CGFloat maxX = -1.0;

            for (CFIndex i = 0; i < count; i++) {
                CFTypeRef child = CFArrayGetValueAtIndex((CFArrayRef)childrenRef, i);
                if (!child || CFGetTypeID(child) != AXUIElementGetTypeID()) continue;
                AXUIElementRef item = (AXUIElementRef)child;

                NSString *identifier = AXCopyStringAttribute(item, kAXIdentifierAttribute) ?: @"";
                NSString *desc = AXCopyStringAttribute(item, kAXDescriptionAttribute) ?: @"";
                NSString *title = AXCopyStringAttribute(item, kAXTitleAttribute) ?: @"";
                NSString *combined = [NSString stringWithFormat:@"%@ %@ %@", identifier, desc, title];

                if ([combined rangeOfString:@"clock" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                    [combined rangeOfString:@"notification" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                    [combined rangeOfString:@"时钟"].location != NSNotFound ||
                    [combined rangeOfString:@"通知"].location != NSNotFound) {
                    matchedItem = item;
                    break;
                }

                CGPoint pos = CGPointZero;
                if (AXCopyPositionAttribute(item, &pos) && (!rightmostItem || pos.x > maxX)) {
                    rightmostItem = item;
                    maxX = pos.x;
                }
            }

            AXUIElementRef targetItem = matchedItem ?: ([bundleId isEqualToString:@"com.apple.controlcenter"] ? rightmostItem : NULL);
            if (targetItem) {
                pressed = (AXUIElementPerformAction(targetItem, kAXPressAction) == kAXErrorSuccess);
            }
        }

        if (childrenRef) CFRelease(childrenRef);
        CFRelease(menuBarRef);
        CFRelease(appRef);
        if (pressed) return YES;
    }
    return NO;
}

- (void)triggerContextMenuAction {
    if (AXIsProcessTrusted()) {
        AXUIElementRef systemWide = AXUIElementCreateSystemWide();
        if (systemWide) {
            CFTypeRef focusedRef = NULL;
            if (AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute, &focusedRef) == kAXErrorSuccess && focusedRef) {
                BOOL shown = (CFGetTypeID(focusedRef) == AXUIElementGetTypeID()) &&
                    (AXUIElementPerformAction((AXUIElementRef)focusedRef, kAXShowMenuAction) == kAXErrorSuccess);
                CFRelease(focusedRef);
                if (shown) {
                    CFRelease(systemWide);
                    return;
                }
            }
            CFRelease(systemWide);
        }
    }
    CGEventRef locEvent = CGEventCreate(NULL);
    if (!locEvent) return;
    CGPoint loc = CGEventGetLocation(locEvent);
    CFRelease(locEvent);
    CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventRightMouseDown, loc, kCGMouseButtonRight);
    CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventRightMouseUp, loc, kCGMouseButtonRight);
    if (down) {
        CGEventSetIntegerValueField(down, kCGEventSourceUserData, kSyntheticKeyMarker);
        CGEventPost(kCGHIDEventTap, down);
        CFRelease(down);
    }
    if (up) {
        CGEventSetIntegerValueField(up, kCGEventSourceUserData, kSyntheticKeyMarker);
        CGEventPost(kCGHIDEventTap, up);
        CFRelease(up);
    }
}

- (void)prepareSnapNoteAndTriggerGlobalNewNote:(NSString *)actionId shortcut:(NSString *)shortcut {
    if (actionId.length == 0 || ![shortcut isKindOfClass:[NSString class]] || ![shortcut hasPrefix:@"shortcut:"]) {
        Emit(@"action_error", @{@"message": @"闪念笔记动作缺少请求标识。"});
        return;
    }
    if (self.snapnotePendingActionId) {
        Emit(@"action_error", @{@"actionId": actionId, @"message": @"已有闪念笔记动作正在执行。"});
        return;
    }
    self.snapnotePendingActionId = actionId;
    self.snapnoteShortcutSent = NO;
    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    NSURL *appURL = [workspace URLForApplicationWithBundleIdentifier:@"com.geekholt.snapnote"];
    if (!appURL) {
        self.snapnotePendingActionId = nil;
        Emit(@"action_error", @{@"actionId": actionId, @"message": @"找不到闪念笔记 App。"});
        return;
    }
    NSRunningApplication *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.geekholt.snapnote"].firstObject;
    if (running) {
        [self sendSnapNoteGlobalNewNoteShortcutWithActionId:actionId shortcut:shortcut attempt:0];
        return;
    }
    NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
    configuration.activates = YES;
    [workspace openApplicationAtURL:appURL configuration:configuration completionHandler:^(NSRunningApplication *application, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.stopped || ![self.snapnotePendingActionId isEqualToString:actionId]) return;
            if (error || !application) {
                self.snapnotePendingActionId = nil;
                Emit(@"action_error", @{@"actionId": actionId, @"message": @"无法启动闪念笔记 App。"});
                return;
            }
            [self sendSnapNoteGlobalNewNoteShortcutWithActionId:actionId shortcut:shortcut attempt:0];
        });
    }];
}

- (void)sendSnapNoteGlobalNewNoteShortcutWithActionId:(NSString *)actionId shortcut:(NSString *)shortcut attempt:(NSUInteger)attempt {
    if (self.stopped || ![self.snapnotePendingActionId isEqualToString:actionId]) return;
    NSRunningApplication *snapNote = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.geekholt.snapnote"].firstObject;
    if (!snapNote || !snapNote.isFinishedLaunching) {
        if (attempt < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self sendSnapNoteGlobalNewNoteShortcutWithActionId:actionId shortcut:shortcut attempt:attempt + 1];
            });
        } else {
            self.snapnotePendingActionId = nil;
            Emit(@"action_error", @{@"actionId": actionId, @"message": @"闪念笔记未完成启动，未发送所设快捷键。"});
        }
        return;
    }
    // Re-check before the side effect; the method and cancellation execute on
    // the same main queue, so cancellation cannot interleave this sequence.
    if (self.stopped || ![self.snapnotePendingActionId isEqualToString:actionId]) return;
    self.snapnoteShortcutSent = YES;
    [self postSnapNoteGlobalNewNoteShortcut:shortcut];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self completeSnapNoteNewNoteActionWithActionId:actionId];
    });
}

- (void)postSnapNoteGlobalNewNoteShortcut:(NSString *)shortcut {
    if (![shortcut isKindOfClass:[NSString class]]) return;
    NSArray<NSString *> *parts = [shortcut componentsSeparatedByString:@":"];
    if (parts.count != 3) return;
    uint16_t keyCode = [self keyCodeForName:parts[2]];
    if (keyCode == UINT16_MAX) return;
    NSArray<NSString *> *modifiers = [parts[1].lowercaseString isEqualToString:@"none"]
        ? @[]
        : [parts[1] componentsSeparatedByString:@"+"];
    static NSDictionary<NSString *, NSNumber *> *codes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        codes = @{
            @"command": @0x37, @"cmd": @0x37,
            @"option": @0x3A, @"alt": @0x3A,
            @"control": @0x3B, @"ctrl": @0x3B,
            @"shift": @0x38,
            @"fn": @0x3F
        };
    });
    CGEventFlags flags = 0;
    NSMutableArray<NSString *> *pressed = [NSMutableArray new];
    for (NSString *rawModifier in modifiers) {
        NSString *modifier = rawModifier.lowercaseString;
        NSNumber *code = codes[modifier];
        if (!code) continue;
        flags |= [self flagsForModifiers:@[modifier]];
        [self postKeyCode:code.unsignedShortValue keyDown:YES flags:flags];
        [pressed addObject:modifier];
    }
    [self postKeyCodeWithoutText:keyCode keyDown:YES flags:flags];
    [self postKeyCodeWithoutText:keyCode keyDown:NO flags:flags];
    for (NSString *modifier in pressed.reverseObjectEnumerator) {
        flags &= ~[self flagsForModifiers:@[modifier]];
        [self postKeyCode:[codes[modifier] unsignedShortValue] keyDown:NO flags:flags];
    }
}

- (void)completeSnapNoteNewNoteActionWithActionId:(NSString *)actionId {
    if (self.stopped || ![self.snapnotePendingActionId isEqualToString:actionId]) return;
    self.snapnotePendingActionId = nil;
    self.snapnoteShortcutSent = NO;
    NSRunningApplication *frontmost = [NSWorkspace sharedWorkspace].frontmostApplication;
    if (![frontmost.bundleIdentifier isEqualToString:@"com.geekholt.snapnote"]) {
        Emit(@"action_error", @{@"actionId": actionId, @"message": @"闪念笔记没有保持在前台，插件未继续处理。"});
        return;
    }
    if (![self postUnicodeChunk:@"."]) {
        Emit(@"action_error", @{@"actionId": actionId, @"message": @"无法输入句点，未继续添加标签。"});
        return;
    }
    Emit(@"action_done", @{@"actionId": actionId, @"message": @"已输入句点；等待本机接口核对新笔记。"});
}

- (void)prepareAppleNotesAndCreateNewNoteWithActionId:(NSString *)actionId tag:(NSString *)tag {
    if (self.snapnotePendingActionId) {
        NSMutableDictionary *payload = [@{@"message": @"已有笔记动作正在执行。"} mutableCopy];
        if (actionId.length > 0) payload[@"actionId"] = actionId;
        Emit(@"action_error", payload);
        return;
    }
    NSString *effectiveActionId = actionId.length > 0 ? actionId : [NSUUID UUID].UUIDString.lowercaseString;
    self.snapnotePendingActionId = effectiveActionId;
    self.snapnoteShortcutSent = NO;

    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    NSURL *appURL = [workspace URLForApplicationWithBundleIdentifier:@"com.apple.Notes"];
    if (!appURL) {
        NSURL *fallbackURL = [NSURL fileURLWithPath:@"/System/Applications/Notes.app" isDirectory:YES];
        if ([[NSFileManager defaultManager] fileExistsAtPath:fallbackURL.path]) {
            appURL = fallbackURL;
        }
    }
    if (!appURL) {
        self.snapnotePendingActionId = nil;
        NSMutableDictionary *payload = [@{@"message": @"找不到系统备忘录 App。"} mutableCopy];
        if (actionId.length > 0) payload[@"actionId"] = actionId;
        Emit(@"action_error", payload);
        return;
    }

    NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
    configuration.activates = YES;
    [workspace openApplicationAtURL:appURL configuration:configuration completionHandler:^(NSRunningApplication *application, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.stopped || ![self.snapnotePendingActionId isEqualToString:effectiveActionId]) return;
            if (error || !application) {
                self.snapnotePendingActionId = nil;
                NSMutableDictionary *payload = [@{@"message": @"无法启动系统备忘录 App。"} mutableCopy];
                if (actionId.length > 0) payload[@"actionId"] = actionId;
                Emit(@"action_error", payload);
                return;
            }
            [self waitForAppleNotesFrontmostAndSendNewNoteWithActionId:effectiveActionId
                                                      originalActionId:actionId
                                                                   tag:tag
                                                               attempt:0];
        });
    }];
}

- (void)waitForAppleNotesFrontmostAndSendNewNoteWithActionId:(NSString *)effectiveActionId
                                            originalActionId:(NSString *)originalActionId
                                                         tag:(NSString *)tag
                                                     attempt:(NSUInteger)attempt {
    if (self.stopped || ![self.snapnotePendingActionId isEqualToString:effectiveActionId]) return;
    NSRunningApplication *notesApp = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.Notes"].firstObject;
    NSRunningApplication *frontmost = [NSWorkspace sharedWorkspace].frontmostApplication;
    BOOL isFrontmost = notesApp && notesApp.isFinishedLaunching && [frontmost.bundleIdentifier isEqualToString:@"com.apple.Notes"];
    if (!isFrontmost) {
        if (notesApp && (attempt == 0 || attempt == 5)) {
            [notesApp activateWithOptions:NSApplicationActivateIgnoringOtherApps];
        }
        if (attempt < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self waitForAppleNotesFrontmostAndSendNewNoteWithActionId:effectiveActionId
                                                          originalActionId:originalActionId
                                                                       tag:tag
                                                                   attempt:attempt + 1];
            });
        } else {
            self.snapnotePendingActionId = nil;
            NSMutableDictionary *payload = [@{@"message": @"备忘录未切到前台，未发送新建快捷键。"} mutableCopy];
            if (originalActionId.length > 0) payload[@"actionId"] = originalActionId;
            Emit(@"action_error", payload);
        }
        return;
    }

    if (self.stopped || ![self.snapnotePendingActionId isEqualToString:effectiveActionId]) return;
    self.snapnoteShortcutSent = YES;
    [self postSnapNoteGlobalNewNoteShortcut:@"shortcut:command:N"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self completeAppleNotesNewNoteWithActionId:effectiveActionId originalActionId:originalActionId tag:tag];
    });
}

- (void)completeAppleNotesNewNoteWithActionId:(NSString *)effectiveActionId
                             originalActionId:(NSString *)originalActionId
                                          tag:(NSString *)tag {
    if (self.stopped || ![self.snapnotePendingActionId isEqualToString:effectiveActionId]) return;
    self.snapnotePendingActionId = nil;
    self.snapnoteShortcutSent = NO;

    NSRunningApplication *frontmost = [NSWorkspace sharedWorkspace].frontmostApplication;
    if (![frontmost.bundleIdentifier isEqualToString:@"com.apple.Notes"]) {
        NSMutableDictionary *payload = [@{@"message": @"备忘录没有保持在前台，未写入标签。"} mutableCopy];
        if (originalActionId.length > 0) payload[@"actionId"] = originalActionId;
        Emit(@"action_error", payload);
        return;
    }

    NSString *cleanTag = [tag isKindOfClass:[NSString class]]
        ? [tag stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        : @"";
    while ([cleanTag hasPrefix:@"#"]) {
        cleanTag = [[cleanTag substringFromIndex:1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }

    if (cleanTag.length > 0) {
        NSString *tagText = [NSString stringWithFormat:@"#%@ ", cleanTag];
        if (![self postUnicodeChunks:tagText]) {
            NSMutableDictionary *payload = [@{@"message": @"无法在备忘录中输入标签。"} mutableCopy];
            if (originalActionId.length > 0) payload[@"actionId"] = originalActionId;
            Emit(@"action_error", payload);
            return;
        }
        __weak RemoteHelper *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            RemoteHelper *helper = weakSelf;
            if (!helper || helper.stopped) return;
            if (![NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier isEqualToString:@"com.apple.Notes"]) {
                NSMutableDictionary *failure = [@{@"message": @"备忘录没有保持在前台，未发送回车。"} mutableCopy];
                if (originalActionId.length > 0) failure[@"actionId"] = originalActionId;
                Emit(@"action_error", failure);
                return;
            }
            [helper postKeyCode:0x24 modifiers:@[]];
            NSMutableDictionary *payload = [@{@"message": @"已新建备忘录并添加标签。"} mutableCopy];
            if (originalActionId.length > 0) payload[@"actionId"] = originalActionId;
            Emit(@"action_done", payload);
        });
        return;
    }

    NSMutableDictionary *payload = [@{@"message": @"已新建备忘录并添加标签。"} mutableCopy];
    if (originalActionId.length > 0) payload[@"actionId"] = originalActionId;
    Emit(@"action_done", payload);
}

- (void)shutdown {
    if (self.stopped) return;
    self.stopped = YES;
    [self releaseAllHeldPassthroughKeys];
    if (self.appSwitcherActive) [self finishAppSwitcher:NO];
    self.activeHeldModifierKeyCode = UINT16_MAX;
    self.keepCaptureOpen = NO;
    self.probePeripheralUUID = nil;
    ATVVCaptureGate gate = self.captureGate;
    ATVVCaptureDisable(&gate);
    self.captureGate = gate;
    [self cancelMicrophoneOpenTimers];
    [self.keepAliveTimer invalidate];
    self.keepAliveTimer = nil;
    [self stopDiscoveryTimer];
    self.scanningEmitted = NO;
    [self closeMicrophoneForcefully];
    [self.central stopScan];
    for (KKRemotePeripheralContext *ctx in [self.remoteContextsByUUID.allValues copy]) {
        if (ctx.peripheral) {
            [self closeMicrophoneForcefullyOnContext:ctx];
            [self.central cancelPeripheralConnection:ctx.peripheral];
        }
    }
    if (self.peripheral) [self.central cancelPeripheralConnection:self.peripheral];
    [self.remoteContextsByUUID removeAllObjects];
    self.capturingPeripheralUUID = nil;
    self.activePeripheralUUID = nil;
    [self teardownKeyboardTap];
    [self stopHID];
    Emit(@"helper_stopped", @{});
#ifndef KKMIC_HELPER_TESTING
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        exit(0);
    });
#endif
}

@end

#ifndef KKMIC_HELPER_TESTING
int main(void) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        gOutputLock = [NSObject new];
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        RemoteHelper *helper = [RemoteHelper new];
        [helper start];
        [NSApp run];
    }
    return 0;
}
#endif
