#ifndef KKMIC_GOOGLE_REMOTE_PROFILES_H
#define KKMIC_GOOGLE_REMOTE_PROFILES_H

#include <ctype.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

/* Standard Bluetooth/USB HID, Device Information Service (DIS), and Android TV
 * Voice (ATVV) interoperability definitions for Google-form-factor and Android
 * TV voice remotes. */

#define KK_GOOGLE_REMOTE_VENDOR_ID         0x18D1U
#define KK_GOOGLE_REMOTE_PRODUCT_ID_G9N9N  0x9450U
#define KK_GOOGLE_REMOTE_REV_OFFICIAL_A    0x0110U
#define KK_GOOGLE_REMOTE_REV_CLONE_B       0x011BU

#define KK_APPLE_USB_VENDOR_ID             0x05ACU
#define KK_APPLE_BT_VENDOR_ID              0x004CU

#define KK_HID_USAGE_PAGE_KEYBOARD         0x07U
#define KK_HID_USAGE_PAGE_CONSUMER         0x0CU

#define KK_ATVV_OPCODE_CAPS_RESP           0x0BU
#define KK_ATVV_VERSION_0_4                0x0004U
#define KK_ATVV_VERSION_1_0                0x0100U
#define KK_ATVV_CODEC_ADPCM_8K             0x01U
#define KK_ATVV_CODEC_ADPCM_16K            0x02U
#define KK_ATVV_MAX_FRAME_SIZE             512U

#define KK_DIS_PNP_SOURCE_BT_SIG           0x01U
#define KK_DIS_PNP_SOURCE_USB_IF           0x02U

typedef enum {
    KKGoogleRemoteVariantUnknown = 0,
    KKGoogleRemoteVariantOfficialA = 1,
    KKGoogleRemoteVariantConsumerCloneB = 2,
} KKGoogleRemoteVariant;

typedef enum {
    KKGoogleModelFamilyUnknown = 0,
    KKGoogleModelFamilyG9N9N = 1,
    KKGoogleModelFamilyGY3LE = 2,
    KKGoogleModelFamilyGoogleTVGeneric = 3,
    KKGoogleModelFamilyAndroidTVG10 = 4,
    KKGoogleModelFamilyAndroidTVG20S = 5,
    KKGoogleModelFamilyAndroidTVUR02 = 6,
    KKGoogleModelFamilyAndroidTVATVV = 7,
} KKGoogleModelFamily;

typedef enum {
    KKGoogleDetailedVariantUnknown = 0,
    KKGoogleDetailedVariantG9N9NNative26_2 = 1,
    KKGoogleDetailedVariantG9N9NShort26_7 = 2,
    KKGoogleDetailedVariantG9N9NShort26_0 = 3,
    KKGoogleDetailedVariantG9N9NJieLi011B = 4,
    KKGoogleDetailedVariantG9N9N0110 = 5,
    KKGoogleDetailedVariantG9N9NGeneric = 6,
    KKGoogleDetailedVariantGY3LEStreamer = 7,
    KKGoogleDetailedVariantAndroidTVGeneric = 8,
} KKGoogleDetailedVariant;

typedef struct {
    KKGoogleModelFamily modelFamily;
    KKGoogleDetailedVariant detailedVariant;
    KKGoogleRemoteVariant legacyVariant;
    bool requiresBtleLogRecovery;
    bool shouldSeizeHID;
    bool usesDelayedHostOpenATVV;
    bool hasShortTapDelayedStopQuirk;
    bool hasSilent60sCutoffQuirk;
} KKGoogleRemoteProfile;

typedef struct {
    uint8_t vendorIdSource;
    uint16_t vendorId;
    uint16_t productId;
    uint16_t productVersion;
} KKGoogleDISPnPID;

typedef struct {
    bool handled;
    uint8_t canonicalButton;
} KKGoogleHIDButtonEvent;

typedef struct {
    uint16_t version;
    uint8_t supportedCodecs;
    uint8_t selectedCodec;
    uint8_t assistantModel;
    uint16_t frameSize;
    uint32_t sampleRate;
} KKATVVCapabilities;

static inline const char *KKGoogleRemoteVariantName(KKGoogleRemoteVariant variant) {
    switch (variant) {
        case KKGoogleRemoteVariantOfficialA:
            return "official_a";
        case KKGoogleRemoteVariantConsumerCloneB:
            return "consumer_clone_b";
        case KKGoogleRemoteVariantUnknown:
        default:
            return "unknown";
    }
}

static inline const char *KKGoogleModelFamilyName(KKGoogleModelFamily family) {
    switch (family) {
        case KKGoogleModelFamilyG9N9N:
            return "g9n9n";
        case KKGoogleModelFamilyGY3LE:
            return "gy3le";
        case KKGoogleModelFamilyGoogleTVGeneric:
            return "google_tv_generic";
        case KKGoogleModelFamilyAndroidTVG10:
            return "android_tv_g10";
        case KKGoogleModelFamilyAndroidTVG20S:
            return "android_tv_g20s";
        case KKGoogleModelFamilyAndroidTVUR02:
            return "android_tv_ur02";
        case KKGoogleModelFamilyAndroidTVATVV:
            return "android_tv_atvv";
        case KKGoogleModelFamilyUnknown:
        default:
            return "unknown";
    }
}

static inline const char *KKGoogleDetailedVariantName(KKGoogleDetailedVariant variant) {
    switch (variant) {
        case KKGoogleDetailedVariantG9N9NNative26_2:
            return "g9n9n_native_26_2";
        case KKGoogleDetailedVariantG9N9NShort26_7:
            return "g9n9n_short_26_7";
        case KKGoogleDetailedVariantG9N9NShort26_0:
            return "g9n9n_short_26_0";
        case KKGoogleDetailedVariantG9N9NJieLi011B:
            return "g9n9n_jieli_011b";
        case KKGoogleDetailedVariantG9N9N0110:
            return "g9n9n_0110";
        case KKGoogleDetailedVariantG9N9NGeneric:
            return "g9n9n_generic";
        case KKGoogleDetailedVariantGY3LEStreamer:
            return "gy3le_streamer";
        case KKGoogleDetailedVariantAndroidTVGeneric:
            return "android_tv_generic";
        case KKGoogleDetailedVariantUnknown:
        default:
            return "unknown";
    }
}

static inline bool KKGoogleStringContainsCI(const char *haystack, const char *needle) {
    if (!haystack || !needle || needle[0] == '\0') return false;
    const size_t needleLen = strlen(needle);
    for (const char *p = haystack; *p != '\0'; p++) {
        size_t i = 0;
        while (i < needleLen && p[i] != '\0' &&
               tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) {
            i++;
        }
        if (i == needleLen) return true;
    }
    return false;
}

/* Normalize a BLE/HID name by trimming outer whitespace, lowercasing ASCII,
 * replacing '_' and '-' with spaces, and collapsing runs of whitespace. */
static inline size_t KKGoogleNormalizeDeviceName(const char *input, char *out, size_t outCap) {
    if (!out || outCap == 0) return 0;
    out[0] = '\0';
    if (!input) return 0;

    size_t written = 0;
    bool prevSpace = true;
    for (const unsigned char *p = (const unsigned char *)input; *p != '\0'; p++) {
        unsigned char ch = *p;
        if (ch < 0x80U && (isspace(ch) || ch == '_' || ch == '-')) {
            if (!prevSpace && written + 1 < outCap) {
                out[written++] = ' ';
                prevSpace = true;
            }
            continue;
        }
        if (written + 1 >= outCap) break;
        out[written++] = (ch < 0x80U) ? (char)tolower(ch) : (char)ch;
        prevSpace = false;
    }
    while (written > 0 && out[written - 1] == ' ') {
        written--;
    }
    out[written] = '\0';
    return written;
}

/* Match a whole space/punctuation-delimited ASCII token inside an already
 * normalized lowercase string. */
static inline bool KKGoogleNormalizedContainsToken(const char *normalized, const char *token) {
    if (!normalized || !token || token[0] == '\0') return false;
    const size_t tokenLen = strlen(token);
    const char *p = normalized;
    while (*p != '\0') {
        const char *found = strstr(p, token);
        if (!found) return false;
        const bool leftBoundary = (found == normalized) || !isalnum((unsigned char)found[-1]);
        const unsigned char after = (unsigned char)found[tokenLen];
        const bool rightBoundary = (after == '\0') || !isalnum(after);
        if (leftBoundary && rightBoundary) return true;
        p = found + 1;
    }
    return false;
}

/* Explicitly exclude non-Google-lookalike remotes so we never hijack unrelated
 * vendor remotes over BLE or HID. */
static inline bool KKGoogleNameIsExcludedNonGoogleRemote(const char *name) {
    if (!name || name[0] == '\0') return false;
    char norm[256];
    if (KKGoogleNormalizeDeviceName(name, norm, sizeof(norm)) == 0) return false;

    static const char *const kExcludedSubstrings[] = {
        "xiaomi",
        "mi rc",
        "mi remote",
        "siri",
        "apple tv",
        "apple remote",
        "fire tv",
        "roku",
        "nvidia shield",
        "shield tv",
    };
    for (size_t i = 0; i < sizeof(kExcludedSubstrings) / sizeof(kExcludedSubstrings[0]); i++) {
        if (strstr(norm, kExcludedSubstrings[i]) != NULL) {
            return true;
        }
    }
    return false;
}

/* Match a BLE or HID product name to a Google-form-factor or Android TV remote
 * family. Excluded vendor names always return KKGoogleModelFamilyUnknown. */
static inline KKGoogleModelFamily KKGoogleMatchModelFamilyByName(const char *name) {
    if (!name || name[0] == '\0') return KKGoogleModelFamilyUnknown;
    if (KKGoogleNameIsExcludedNonGoogleRemote(name)) return KKGoogleModelFamilyUnknown;

    char norm[256];
    if (KKGoogleNormalizeDeviceName(name, norm, sizeof(norm)) == 0) {
        return KKGoogleModelFamilyUnknown;
    }

    /* Google TV Streamer Voice Remote (GY3LE) */
    if (strstr(norm, "gy3le") != NULL ||
        strstr(norm, "google tv streamer") != NULL ||
        KKGoogleNormalizedContainsToken(norm, "streamer")) {
        return KKGoogleModelFamilyGY3LE;
    }

    /* Chromecast Voice Remote (G9N9N) */
    if (strstr(norm, "g9n9n") != NULL ||
        strstr(norm, "chromecast") != NULL) {
        return KKGoogleModelFamilyG9N9N;
    }

    /* Generic Google TV remote */
    if (strstr(norm, "google tv") != NULL) {
        return KKGoogleModelFamilyGoogleTVGeneric;
    }

    /* Known Android TV lookalike remotes */
    if (strstr(norm, "remote g10") != NULL ||
        strstr(norm, "remoteg10") != NULL ||
        KKGoogleNormalizedContainsToken(norm, "g10") ||
        KKGoogleNormalizedContainsToken(norm, "g10s")) {
        return KKGoogleModelFamilyAndroidTVG10;
    }
    if (strstr(norm, "g20s") != NULL) {
        return KKGoogleModelFamilyAndroidTVG20S;
    }
    if (KKGoogleNormalizedContainsToken(norm, "ur02") || strstr(norm, "ur02") != NULL) {
        return KKGoogleModelFamilyAndroidTVUR02;
    }

    /* Generic Android TV ATVV voice remotes */
    if (strstr(norm, "android tv remote") != NULL ||
        strstr(norm, "atv remote") != NULL ||
        strstr(norm, "voice remote") != NULL) {
        return KKGoogleModelFamilyAndroidTVATVV;
    }

    return KKGoogleModelFamilyUnknown;
}

static inline bool KKGoogleFirmwareMatchesVersion(const char *firmware, const char *target) {
    if (!firmware || !target || target[0] == '\0') return false;
    while (*firmware != '\0' && isspace((unsigned char)*firmware)) firmware++;
    const size_t len = strlen(target);
    if (strncmp(firmware, target, len) != 0) return false;
    const unsigned char next = (unsigned char)firmware[len];
    return next == '\0' || next == '.' || next == '-' || next == '_' || isspace(next);
}

/* Parse Bluetooth SIG Device Information Service PnP ID (0x2A50, 7 bytes). */
static inline bool KKGoogleParseDISPnPID(
    const uint8_t *bytes,
    size_t length,
    KKGoogleDISPnPID *outPnP
) {
    if (!bytes || !outPnP || length != 7U) return false;
    const uint8_t source = bytes[0];
    if (source != KK_DIS_PNP_SOURCE_BT_SIG && source != KK_DIS_PNP_SOURCE_USB_IF) {
        return false;
    }
    outPnP->vendorIdSource = source;
    outPnP->vendorId = (uint16_t)bytes[1] | ((uint16_t)bytes[2] << 8);
    outPnP->productId = (uint16_t)bytes[3] | ((uint16_t)bytes[4] << 8);
    outPnP->productVersion = (uint16_t)bytes[5] | ((uint16_t)bytes[6] << 8);
    return true;
}

/* Decide whether an IOHIDDevice matched by IOHIDManager belongs to a supported
 * Google-form-factor or Android TV voice remote (preventing accidental capture
 * of Apple keyboards, generic keyboards/mice, or excluded vendor remotes). */
static inline bool KKGoogleHIDDeviceShouldMatch(
    uint16_t vendorId,
    uint16_t productId,
    const char *productName,
    const char *manufacturer,
    const char *transport,
    bool isConsumerOrKeyboardRemote
) {
    if (vendorId == KK_APPLE_USB_VENDOR_ID || vendorId == KK_APPLE_BT_VENDOR_ID) {
        return false;
    }
    if (KKGoogleNameIsExcludedNonGoogleRemote(productName) ||
        KKGoogleNameIsExcludedNonGoogleRemote(manufacturer)) {
        return false;
    }

    if (vendorId == KK_GOOGLE_REMOTE_VENDOR_ID) {
        if (productId == KK_GOOGLE_REMOTE_PRODUCT_ID_G9N9N) {
            return true;
        }
        if (KKGoogleMatchModelFamilyByName(productName) != KKGoogleModelFamilyUnknown) {
            return true;
        }
        if (isConsumerOrKeyboardRemote &&
            transport &&
            KKGoogleStringContainsCI(transport, "bluetooth")) {
            return true;
        }
        return false;
    }

    if (!isConsumerOrKeyboardRemote) {
        return false;
    }
    return KKGoogleMatchModelFamilyByName(productName) != KKGoogleModelFamilyUnknown;
}

static inline KKGoogleRemoteVariant KKGoogleClassifyRemoteVariant(
    uint16_t vendorId,
    uint16_t productId,
    uint16_t versionNumber,
    const char *manufacturer,
    bool declaresPrivilegedInput
) {
    if (vendorId != KK_GOOGLE_REMOTE_VENDOR_ID ||
        productId != KK_GOOGLE_REMOTE_PRODUCT_ID_G9N9N) {
        return KKGoogleRemoteVariantUnknown;
    }
    if (versionNumber == KK_GOOGLE_REMOTE_REV_CLONE_B ||
        declaresPrivilegedInput ||
        KKGoogleStringContainsCI(manufacturer, "jieli")) {
        return KKGoogleRemoteVariantConsumerCloneB;
    }
    return KKGoogleRemoteVariantOfficialA;
}

static inline KKGoogleRemoteProfile KKGoogleClassifyRemoteProfile(
    uint16_t vendorId,
    uint16_t productId,
    uint16_t hidVersion,
    const char *productName,
    const char *manufacturer,
    const char *modelNumber,
    const char *firmwareRevision,
    bool declaresPrivilegedInput,
    uint16_t atvvFrameSize,
    bool matchedViaATVV
) {
    KKGoogleRemoteProfile profile;
    memset(&profile, 0, sizeof(profile));

    const bool isExcluded =
        (vendorId != KK_GOOGLE_REMOTE_VENDOR_ID) &&
        (KKGoogleNameIsExcludedNonGoogleRemote(productName) ||
         KKGoogleNameIsExcludedNonGoogleRemote(manufacturer));
    if (isExcluded) {
        return profile;
    }

    KKGoogleModelFamily family = KKGoogleModelFamilyUnknown;
    const KKGoogleModelFamily nameFamily = KKGoogleMatchModelFamilyByName(productName);
    const KKGoogleModelFamily modelFamilyFromDIS = KKGoogleMatchModelFamilyByName(modelNumber);

    if (vendorId == KK_GOOGLE_REMOTE_VENDOR_ID &&
        productId == KK_GOOGLE_REMOTE_PRODUCT_ID_G9N9N) {
        family = KKGoogleModelFamilyG9N9N;
    } else if (modelFamilyFromDIS == KKGoogleModelFamilyGY3LE ||
               nameFamily == KKGoogleModelFamilyGY3LE) {
        family = KKGoogleModelFamilyGY3LE;
    } else if (vendorId == KK_GOOGLE_REMOTE_VENDOR_ID) {
        if (nameFamily != KKGoogleModelFamilyUnknown) {
            family = nameFamily;
        } else if (modelFamilyFromDIS != KKGoogleModelFamilyUnknown) {
            family = modelFamilyFromDIS;
        } else {
            family = KKGoogleModelFamilyGoogleTVGeneric;
        }
    } else if (nameFamily != KKGoogleModelFamilyUnknown) {
        family = nameFamily;
    } else if (modelFamilyFromDIS != KKGoogleModelFamilyUnknown) {
        family = modelFamilyFromDIS;
    } else if (matchedViaATVV) {
        family = KKGoogleModelFamilyAndroidTVATVV;
    } else {
        return profile;
    }

    profile.modelFamily = family;

    const bool isJieLi011B =
        (hidVersion == KK_GOOGLE_REMOTE_REV_CLONE_B) ||
        KKGoogleStringContainsCI(manufacturer, "jieli") ||
        KKGoogleStringContainsCI(modelNumber, "hid_mouse") ||
        (atvvFrameSize == 247U);

    if (family == KKGoogleModelFamilyG9N9N) {
        if (isJieLi011B || declaresPrivilegedInput) {
            profile.detailedVariant = KKGoogleDetailedVariantG9N9NJieLi011B;
            profile.legacyVariant = KKGoogleRemoteVariantConsumerCloneB;
            profile.requiresBtleLogRecovery = true;
            profile.shouldSeizeHID = false;
            profile.usesDelayedHostOpenATVV = true;
            profile.hasShortTapDelayedStopQuirk = true;
            profile.hasSilent60sCutoffQuirk = true;
            return profile;
        }

        const bool isVerifiedG9N9N =
            (vendorId == KK_GOOGLE_REMOTE_VENDOR_ID &&
             productId == KK_GOOGLE_REMOTE_PRODUCT_ID_G9N9N);
        profile.legacyVariant = isVerifiedG9N9N
            ? KKGoogleRemoteVariantOfficialA
            : KKGoogleRemoteVariantUnknown;
        profile.shouldSeizeHID = isVerifiedG9N9N && !declaresPrivilegedInput;

        if (KKGoogleFirmwareMatchesVersion(firmwareRevision, "26.2")) {
            profile.detailedVariant = KKGoogleDetailedVariantG9N9NNative26_2;
            profile.requiresBtleLogRecovery = false;
        } else if (KKGoogleFirmwareMatchesVersion(firmwareRevision, "26.7")) {
            profile.detailedVariant = KKGoogleDetailedVariantG9N9NShort26_7;
            profile.requiresBtleLogRecovery = true;
        } else if (KKGoogleFirmwareMatchesVersion(firmwareRevision, "26.0")) {
            profile.detailedVariant = KKGoogleDetailedVariantG9N9NShort26_0;
            profile.requiresBtleLogRecovery = true;
        } else if (hidVersion == KK_GOOGLE_REMOTE_REV_OFFICIAL_A) {
            profile.detailedVariant = KKGoogleDetailedVariantG9N9N0110;
            profile.requiresBtleLogRecovery = false;
        } else {
            profile.detailedVariant = KKGoogleDetailedVariantG9N9NGeneric;
            profile.requiresBtleLogRecovery = false;
            profile.shouldSeizeHID = false;
        }
        return profile;
    }

    if (family == KKGoogleModelFamilyGY3LE) {
        profile.detailedVariant = KKGoogleDetailedVariantGY3LEStreamer;
        profile.legacyVariant = KKGoogleRemoteVariantUnknown;
        profile.requiresBtleLogRecovery = false;
        profile.shouldSeizeHID = false;
        if (atvvFrameSize == 247U) {
            profile.usesDelayedHostOpenATVV = true;
            profile.hasShortTapDelayedStopQuirk = true;
            profile.hasSilent60sCutoffQuirk = true;
        }
        return profile;
    }

    profile.detailedVariant = KKGoogleDetailedVariantAndroidTVGeneric;
    profile.legacyVariant = KKGoogleRemoteVariantUnknown;
    profile.requiresBtleLogRecovery = false;
    profile.shouldSeizeHID = false;
    if (isJieLi011B) {
        profile.usesDelayedHostOpenATVV = true;
        profile.hasShortTapDelayedStopQuirk = true;
        profile.hasSilent60sCutoffQuirk = true;
    }
    return profile;
}

/* Map USB HID Consumer Control Page (0x0C) 16-bit usages to kkMic canonical
 * single-byte button identifiers (formatted as 2 uppercase hex chars). */
static inline uint8_t KKGoogleCanonicalButtonForConsumerUsage(uint16_t usage) {
    switch (usage) {
        case 0x019EU: return 0x01U; /* Power */
        case 0x0042U: return 0x03U; /* Menu Up */
        case 0x0043U: return 0x04U; /* Menu Down */
        case 0x0044U: return 0x05U; /* Menu Left */
        case 0x0045U: return 0x06U; /* Menu Right */
        case 0x0041U: return 0x07U; /* Menu Pick / Select / OK */
        case 0x00E2U: return 0x08U; /* Mute */
        case 0x0221U: return 0x09U; /* AC Search / Voice */
        case 0x0223U: return 0x0AU; /* AC Home */
        case 0x0224U: return 0x0BU; /* AC Back */
        case 0x00E9U: return 0x0CU; /* Volume Increment */
        case 0x00EAU: return 0x0DU; /* Volume Decrement */
        case 0x0077U: return 0x0EU; /* YouTube */
        case 0x0078U: return 0x0FU; /* Netflix */
        case 0x0089U: return 0x11U; /* Input Source (Report ID 1 Consumer usage) */
        case 0x0189U: return 0x11U; /* Input Source (Report ID 2 Consumer usage) */
        default:      return 0x00U;
    }
}

/* Map USB HID Keyboard/Keypad Page (0x07) usages to kkMic canonical button IDs. */
static inline uint8_t KKGoogleCanonicalButtonForKeyboardUsage(uint16_t usage) {
    switch (usage) {
        case 0x0052U: return 0x03U; /* Up Arrow */
        case 0x0051U: return 0x04U; /* Down Arrow */
        case 0x0050U: return 0x05U; /* Left Arrow */
        case 0x004FU: return 0x06U; /* Right Arrow */
        case 0x0028U: return 0x07U; /* Return -> OK */
        case 0x007FU: return 0x08U; /* Mute */
        case 0x004AU: return 0x0AU; /* Home */
        case 0x0029U: return 0x0BU; /* Escape -> Back */
        case 0x0080U: return 0x0CU; /* Volume Up */
        case 0x0081U: return 0x0DU; /* Volume Down */
        default:      return 0x00U;
    }
}

static inline uint8_t KKGoogleCanonicalButtonForHIDUsage(uint32_t usagePage, uint16_t usage) {
    if (usagePage == KK_HID_USAGE_PAGE_CONSUMER) {
        return KKGoogleCanonicalButtonForConsumerUsage(usage);
    }
    if (usagePage == KK_HID_USAGE_PAGE_KEYBOARD) {
        return KKGoogleCanonicalButtonForKeyboardUsage(usage);
    }
    return 0x00U;
}

static inline bool KKGoogleBytesAllZero(const uint8_t *bytes, size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (bytes[i] != 0x00U) return false;
    }
    return true;
}

static inline KKGoogleHIDButtonEvent KKGoogleDecodeKeyboardKey(uint8_t keycode) {
    if (keycode == 0x00U) {
        return (KKGoogleHIDButtonEvent){ true, 0x00U };
    }
    const uint8_t mapped = KKGoogleCanonicalButtonForKeyboardUsage((uint16_t)keycode);
    if (mapped != 0x00U) {
        return (KKGoogleHIDButtonEvent){ true, mapped };
    }
    return (KKGoogleHIDButtonEvent){ false, 0x00U };
}

static inline KKGoogleHIDButtonEvent KKGoogleDecodeHIDReport(
    uint32_t reportID,
    const uint8_t *bytes,
    size_t length
) {
    const KKGoogleHIDButtonEvent unhandled = { false, 0x00U };
    if (!bytes || length == 0) return unhandled;

    if (reportID == 0x01U) {
        if (length == 1) {
            return (KKGoogleHIDButtonEvent){ true, bytes[0] };
        }
        if (length == 2) {
            /* On IOHID, [0x01, code] is Report ID + 1-byte payload, so [0x01, 0x00]
             * is a release rather than Power (0x01). */
            if (bytes[0] == 0x01U) {
                return (KKGoogleHIDButtonEvent){ true, bytes[1] };
            }
            if (bytes[1] == 0x00U) {
                return (KKGoogleHIDButtonEvent){ true, bytes[0] };
            }
            return unhandled;
        }
        if (length == 3) {
            /* Native 3-byte Report ID 1 format: [0x01, slot0, slot1] where slots
             * hold 1-based Consumer index values 0x00..0x11 (e.g. FW 26.2). */
            if (bytes[0] == 0x01U && bytes[1] <= 0x11U && bytes[2] <= 0x11U) {
                if (bytes[1] != 0x00U) {
                    return (KKGoogleHIDButtonEvent){ true, bytes[1] };
                }
                return (KKGoogleHIDButtonEvent){ true, bytes[2] };
            }
            return unhandled;
        }
        if (length == 9) {
            if (bytes[0] == 0x01U) {
                return KKGoogleDecodeKeyboardKey(bytes[3]);
            }
            return unhandled;
        }
        if (length == 8) {
            /* Distinguish 8-byte prefixed keyboard report [0x01, 0, 0, key1, ...]
             * from Variant A Power [0x01, 0, 0, 0, 0, 0, 0, 0]. */
            if (bytes[0] == 0x01U && bytes[1] == 0x00U && bytes[2] == 0x00U) {
                if (bytes[3] != 0x00U) {
                    return KKGoogleDecodeKeyboardKey(bytes[3]);
                }
                if (KKGoogleBytesAllZero(bytes + 1, 7)) {
                    return (KKGoogleHIDButtonEvent){ true, 0x01U };
                }
                return unhandled;
            }
            /* Unprefixed 8-byte USB Boot Keyboard [0, 0, key1, ...] or all-zero release. */
            if (bytes[0] == 0x00U && bytes[1] == 0x00U) {
                if (bytes[2] != 0x00U) {
                    return KKGoogleDecodeKeyboardKey(bytes[2]);
                }
                return (KKGoogleHIDButtonEvent){ true, 0x00U };
            }
            /* Variant A 8-byte vendor button report [code, 0, 0, 0, 0, 0, 0, 0]. */
            if (KKGoogleBytesAllZero(bytes + 1, 7)) {
                return (KKGoogleHIDButtonEvent){ true, bytes[0] };
            }
            /* Unprefixed 8-byte USB Boot Keyboard with modifier [mod, 0, key1, ...]. */
            if (bytes[1] == 0x00U && bytes[2] != 0x00U) {
                return KKGoogleDecodeKeyboardKey(bytes[2]);
            }
            return unhandled;
        }
        if (length > 9 && bytes[0] == 0x01U && bytes[1] == 0x00U && bytes[2] == 0x00U) {
            return KKGoogleDecodeKeyboardKey(bytes[3]);
        }
        return unhandled;
    }

    if (reportID == 0x02U) {
        uint16_t usage = 0x0000U;
        if (length == 2) {
            usage = (uint16_t)bytes[0] | ((uint16_t)bytes[1] << 8);
        } else if ((length == 3 || length == 4) && bytes[0] == 0x02U) {
            usage = (uint16_t)bytes[1] | ((uint16_t)bytes[2] << 8);
        } else {
            return unhandled;
        }
        if (usage == 0x0000U) {
            return (KKGoogleHIDButtonEvent){ true, 0x00U };
        }
        const uint8_t mapped = KKGoogleCanonicalButtonForConsumerUsage(usage);
        if (mapped != 0x00U) {
            return (KKGoogleHIDButtonEvent){ true, mapped };
        }
        return unhandled;
    }

    return unhandled;
}

static inline bool KKATVVParseCapabilities(
    const uint8_t *bytes,
    size_t length,
    KKATVVCapabilities *outCaps
) {
    if (!bytes || !outCaps) return false;
    memset(outCaps, 0, sizeof(*outCaps));

    if (length < 7 || bytes[0] != KK_ATVV_OPCODE_CAPS_RESP) {
        return false;
    }

    const uint16_t version = ((uint16_t)bytes[1] << 8) | (uint16_t)bytes[2];
    uint8_t codecs = 0;
    uint8_t assistantModel = 0;
    uint16_t frameSize = 0;

    if (version == KK_ATVV_VERSION_0_4) {
        if (length < 9) return false;
        codecs = bytes[4];
        assistantModel = 0;
        frameSize = ((uint16_t)bytes[5] << 8) | (uint16_t)bytes[6];
    } else if (version == KK_ATVV_VERSION_1_0) {
        codecs = bytes[3];
        assistantModel = (length >= 5) ? bytes[4] : 0;
        frameSize = ((uint16_t)bytes[5] << 8) | (uint16_t)bytes[6];
    } else {
        return false;
    }

    if (frameSize < 1U || frameSize > KK_ATVV_MAX_FRAME_SIZE) {
        return false;
    }

    uint8_t selectedCodec = 0;
    uint32_t sampleRate = 0;
    if ((codecs & KK_ATVV_CODEC_ADPCM_16K) != 0) {
        selectedCodec = KK_ATVV_CODEC_ADPCM_16K;
        sampleRate = 16000U;
    } else if ((codecs & KK_ATVV_CODEC_ADPCM_8K) != 0) {
        selectedCodec = KK_ATVV_CODEC_ADPCM_8K;
        sampleRate = 8000U;
    } else {
        return false;
    }

    outCaps->version = version;
    outCaps->supportedCodecs = codecs;
    outCaps->selectedCodec = selectedCodec;
    outCaps->assistantModel = assistantModel;
    outCaps->frameSize = frameSize;
    outCaps->sampleRate = sampleRate;
    return true;
}

#endif
