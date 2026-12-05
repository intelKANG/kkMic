#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "../Native/Helper/GoogleRemoteProfiles.h"

static void test_variant_classification(void) {
    /* Non-Google or unknown PID -> Unknown */
    assert(KKGoogleClassifyRemoteVariant(0x05AC, 0x9450, 0x0110, "Apple", false) == KKGoogleRemoteVariantUnknown);
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x0001, 0x0110, "Google", false) == KKGoogleRemoteVariantUnknown);
    assert(KKGoogleClassifyRemoteVariant(0x0000, 0x0000, 0x0000, NULL, false) == KKGoogleRemoteVariantUnknown);
    assert(strcmp(KKGoogleRemoteVariantName(KKGoogleRemoteVariantUnknown), "unknown") == 0);

    /* Official Google G9N9N (Variant A): REV 0x0110 or pure Consumer Control */
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x0110, "Google", false) == KKGoogleRemoteVariantOfficialA);
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x0110, NULL, false) == KKGoogleRemoteVariantOfficialA);
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x0000, NULL, false) == KKGoogleRemoteVariantOfficialA);
    assert(strcmp(KKGoogleRemoteVariantName(KKGoogleRemoteVariantOfficialA), "official_a") == 0);

    /* Consumer Clone B: REV 0x011B, privileged Keyboard/Mouse input, or JieLi manufacturer */
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x011B, NULL, false) == KKGoogleRemoteVariantConsumerCloneB);
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x011B, "Google", false) == KKGoogleRemoteVariantConsumerCloneB);
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x0110, "Google", true) == KKGoogleRemoteVariantConsumerCloneB);
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x0000, NULL, true) == KKGoogleRemoteVariantConsumerCloneB);
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x0000, "zhuhai_jieli", false) == KKGoogleRemoteVariantConsumerCloneB);
    assert(KKGoogleClassifyRemoteVariant(0x18D1, 0x9450, 0x0110, "ZhuHai_JieLi Tech", false) == KKGoogleRemoteVariantConsumerCloneB);
    assert(strcmp(KKGoogleRemoteVariantName(KKGoogleRemoteVariantConsumerCloneB), "consumer_clone_b") == 0);
}

typedef struct {
    uint16_t usage;
    uint8_t canonical;
} UsagePair;

static const UsagePair kConsumerTable[] = {
    { 0x019E, 0x01 }, /* Power */
    { 0x0042, 0x03 }, /* Up */
    { 0x0043, 0x04 }, /* Down */
    { 0x0044, 0x05 }, /* Left */
    { 0x0045, 0x06 }, /* Right */
    { 0x0041, 0x07 }, /* Select / OK */
    { 0x00E2, 0x08 }, /* Mute */
    { 0x0221, 0x09 }, /* Voice / AC Search */
    { 0x0223, 0x0A }, /* Home */
    { 0x0224, 0x0B }, /* Back */
    { 0x00E9, 0x0C }, /* Vol+ */
    { 0x00EA, 0x0D }, /* Vol- */
    { 0x0077, 0x0E }, /* YouTube */
    { 0x0078, 0x0F }, /* Netflix */
    { 0x0089, 0x11 }, /* Input (Report ID 1 Consumer usage) */
    { 0x0189, 0x11 }, /* Input (Report ID 2 Consumer usage) */
};

static const UsagePair kKeyboardTable[] = {
    { 0x0052, 0x03 }, /* Up */
    { 0x0051, 0x04 }, /* Down */
    { 0x0050, 0x05 }, /* Left */
    { 0x004F, 0x06 }, /* Right */
    { 0x0028, 0x07 }, /* Return -> OK */
    { 0x0029, 0x0B }, /* Escape -> Back */
    { 0x004A, 0x0A }, /* Home */
    { 0x0080, 0x0C }, /* Vol+ */
    { 0x0081, 0x0D }, /* Vol- */
    { 0x007F, 0x08 }, /* Mute */
};

static void test_usage_mappings(void) {
    /* All 15 Consumer Page (0x0C) mappings */
    for (size_t i = 0; i < sizeof(kConsumerTable) / sizeof(kConsumerTable[0]); i++) {
        assert(KKGoogleCanonicalButtonForConsumerUsage(kConsumerTable[i].usage) == kConsumerTable[i].canonical);
        assert(KKGoogleCanonicalButtonForHIDUsage(0x0C, kConsumerTable[i].usage) == kConsumerTable[i].canonical);
    }
    assert(KKGoogleCanonicalButtonForConsumerUsage(0x0000) == 0x00);
    assert(KKGoogleCanonicalButtonForConsumerUsage(0x0030) == 0x00);
    assert(KKGoogleCanonicalButtonForConsumerUsage(0xFFFF) == 0x00);

    /* All 10 Keyboard Page (0x07) mappings */
    for (size_t i = 0; i < sizeof(kKeyboardTable) / sizeof(kKeyboardTable[0]); i++) {
        assert(KKGoogleCanonicalButtonForKeyboardUsage(kKeyboardTable[i].usage) == kKeyboardTable[i].canonical);
        assert(KKGoogleCanonicalButtonForHIDUsage(0x07, kKeyboardTable[i].usage) == kKeyboardTable[i].canonical);
    }
    assert(KKGoogleCanonicalButtonForKeyboardUsage(0x0000) == 0x00);
    assert(KKGoogleCanonicalButtonForKeyboardUsage(0x0004) == 0x00); /* 'A' */
    assert(KKGoogleCanonicalButtonForKeyboardUsage(0x00E0) == 0x00); /* Left Control */

    /* Unsupported HID usage page */
    assert(KKGoogleCanonicalButtonForHIDUsage(0x01, 0x0042) == 0x00);
    assert(KKGoogleCanonicalButtonForHIDUsage(0xFF00, 0x0052) == 0x00);
}

static void test_hid_report_id_01(void) {
    KKGoogleHIDButtonEvent ev;

    /* NULL / empty */
    ev = KKGoogleDecodeHIDReport(0x01, NULL, 2);
    assert(!ev.handled && ev.canonicalButton == 0x00);
    const uint8_t dummy[] = { 0x01 };
    ev = KKGoogleDecodeHIDReport(0x01, dummy, 0);
    assert(!ev.handled && ev.canonicalButton == 0x00);

    /* 1-byte Variant A [code] */
    const uint8_t r1_voice[] = { 0x09 };
    ev = KKGoogleDecodeHIDReport(0x01, r1_voice, sizeof(r1_voice));
    assert(ev.handled && ev.canonicalButton == 0x09);

    const uint8_t r1_power[] = { 0x01 };
    ev = KKGoogleDecodeHIDReport(0x01, r1_power, sizeof(r1_power));
    assert(ev.handled && ev.canonicalButton == 0x01);

    const uint8_t r1_rel[] = { 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r1_rel, sizeof(r1_rel));
    assert(ev.handled && ev.canonicalButton == 0x00);

    /* 2-byte Variant A [0x01, code] (existing official G9N9N format) */
    const uint8_t r2_voice[] = { 0x01, 0x09 };
    ev = KKGoogleDecodeHIDReport(0x01, r2_voice, sizeof(r2_voice));
    assert(ev.handled && ev.canonicalButton == 0x09);

    const uint8_t r2_rel[] = { 0x01, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r2_rel, sizeof(r2_rel));
    assert(ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r2_power[] = { 0x01, 0x01 };
    ev = KKGoogleDecodeHIDReport(0x01, r2_power, sizeof(r2_power));
    assert(ev.handled && ev.canonicalButton == 0x01);

    const uint8_t r2_unprefixed[] = { 0x0B, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r2_unprefixed, sizeof(r2_unprefixed));
    assert(ev.handled && ev.canonicalButton == 0x0B);

    const uint8_t r2_bad[] = { 0x05, 0x06 };
    ev = KKGoogleDecodeHIDReport(0x01, r2_bad, sizeof(r2_bad));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    /* 8-byte Variant A [code, 0,0,0,0,0,0,0] including Power (0x01) and Release (0x00) */
    const uint8_t r8_power[] = { 0x01, 0, 0, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_power, sizeof(r8_power));
    assert(ev.handled && ev.canonicalButton == 0x01);

    const uint8_t r8_up[] = { 0x03, 0, 0, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_up, sizeof(r8_up));
    assert(ev.handled && ev.canonicalButton == 0x03);

    const uint8_t r8_input[] = { 0x11, 0, 0, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_input, sizeof(r8_input));
    assert(ev.handled && ev.canonicalButton == 0x11);

    const uint8_t r8_rel[] = { 0, 0, 0, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_rel, sizeof(r8_rel));
    assert(ev.handled && ev.canonicalButton == 0x00);

    /* 8-byte unprefixed Boot Keyboard [0x00, 0x00, key1, ...] */
    for (size_t i = 0; i < sizeof(kKeyboardTable) / sizeof(kKeyboardTable[0]); i++) {
        const uint8_t r8_kb[] = { 0x00, 0x00, (uint8_t)kKeyboardTable[i].usage, 0, 0, 0, 0, 0 };
        ev = KKGoogleDecodeHIDReport(0x01, r8_kb, sizeof(r8_kb));
        assert(ev.handled && ev.canonicalButton == kKeyboardTable[i].canonical);
    }
    const uint8_t r8_kb_unmapped[] = { 0x00, 0x00, 0x04, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_kb_unmapped, sizeof(r8_kb_unmapped));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r8_kb_mod[] = { 0x02, 0x00, 0x52, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_kb_mod, sizeof(r8_kb_mod));
    assert(ev.handled && ev.canonicalButton == 0x03);

    /* 8-byte prefixed Keyboard [0x01, 0x00, 0x00, key1, ...] */
    const uint8_t r8_prefixed_kb[] = { 0x01, 0x00, 0x00, 0x52, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_prefixed_kb, sizeof(r8_prefixed_kb));
    assert(ev.handled && ev.canonicalButton == 0x03);

    const uint8_t r8_prefixed_kb_unmapped[] = { 0x01, 0x00, 0x00, 0x04, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_prefixed_kb_unmapped, sizeof(r8_prefixed_kb_unmapped));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r8_prefixed_bad_tail[] = { 0x01, 0x00, 0x00, 0x00, 0x05, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r8_prefixed_bad_tail, sizeof(r8_prefixed_bad_tail));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    /* 9-byte prefixed Boot Keyboard [0x01, mod, res, key1, ...] */
    for (size_t i = 0; i < sizeof(kKeyboardTable) / sizeof(kKeyboardTable[0]); i++) {
        const uint8_t r9_kb[] = { 0x01, 0x00, 0x00, (uint8_t)kKeyboardTable[i].usage, 0, 0, 0, 0, 0 };
        ev = KKGoogleDecodeHIDReport(0x01, r9_kb, sizeof(r9_kb));
        assert(ev.handled && ev.canonicalButton == kKeyboardTable[i].canonical);
    }
    const uint8_t r9_kb_rel[] = { 0x01, 0x00, 0x00, 0x00, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r9_kb_rel, sizeof(r9_kb_rel));
    assert(ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r9_kb_mod[] = { 0x01, 0x02, 0x00, 0x28, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r9_kb_mod, sizeof(r9_kb_mod));
    assert(ev.handled && ev.canonicalButton == 0x07);

    const uint8_t r9_kb_unmapped[] = { 0x01, 0x00, 0x00, 0x04, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r9_kb_unmapped, sizeof(r9_kb_unmapped));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r9_bad_prefix[] = { 0x02, 0x00, 0x00, 0x52, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r9_bad_prefix, sizeof(r9_bad_prefix));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    /* 10-byte prefixed Keyboard */
    const uint8_t r10_kb[] = { 0x01, 0x00, 0x00, 0x29, 0, 0, 0, 0, 0, 0 };
    ev = KKGoogleDecodeHIDReport(0x01, r10_kb, sizeof(r10_kb));
    assert(ev.handled && ev.canonicalButton == 0x0B);

    /* 3-byte native Report ID 1 [0x01, slot0, slot1] (e.g. FW 26.2) */
    const uint8_t r3_power[] = { 0x01, 0x01, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r3_power, sizeof(r3_power));
    assert(ev.handled && ev.canonicalButton == 0x01);

    const uint8_t r3_up[] = { 0x01, 0x03, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r3_up, sizeof(r3_up));
    assert(ev.handled && ev.canonicalButton == 0x03);

    const uint8_t r3_input[] = { 0x01, 0x11, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r3_input, sizeof(r3_input));
    assert(ev.handled && ev.canonicalButton == 0x11);

    const uint8_t r3_chord[] = { 0x01, 0x03, 0x0B };
    ev = KKGoogleDecodeHIDReport(0x01, r3_chord, sizeof(r3_chord));
    assert(ev.handled && ev.canonicalButton == 0x03);

    const uint8_t r3_slot2[] = { 0x01, 0x00, 0x0B };
    ev = KKGoogleDecodeHIDReport(0x01, r3_slot2, sizeof(r3_slot2));
    assert(ev.handled && ev.canonicalButton == 0x0B);

    const uint8_t r3_rel[] = { 0x01, 0x00, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r3_rel, sizeof(r3_rel));
    assert(ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r3_bad_prefix[] = { 0x02, 0x03, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r3_bad_prefix, sizeof(r3_bad_prefix));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r3_out_of_range[] = { 0x01, 0x12, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r3_out_of_range, sizeof(r3_out_of_range));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    /* Unexpected mid-lengths rejected */
    const uint8_t r4_bad[] = { 0x01, 0x03, 0x00, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x01, r4_bad, sizeof(r4_bad));
    assert(!ev.handled && ev.canonicalButton == 0x00);
}

static void test_hid_report_id_02_and_others(void) {
    KKGoogleHIDButtonEvent ev;

    /* 2-byte [lo, hi], 3-byte [0x02, lo, hi], and 4-byte [0x02, lo, hi, btn] for every Consumer usage */
    for (size_t i = 0; i < sizeof(kConsumerTable) / sizeof(kConsumerTable[0]); i++) {
        const uint8_t lo = (uint8_t)(kConsumerTable[i].usage & 0xFFU);
        const uint8_t hi = (uint8_t)((kConsumerTable[i].usage >> 8) & 0xFFU);

        const uint8_t r2[] = { lo, hi };
        ev = KKGoogleDecodeHIDReport(0x02, r2, sizeof(r2));
        assert(ev.handled && ev.canonicalButton == kConsumerTable[i].canonical);

        const uint8_t r3[] = { 0x02, lo, hi };
        ev = KKGoogleDecodeHIDReport(0x02, r3, sizeof(r3));
        assert(ev.handled && ev.canonicalButton == kConsumerTable[i].canonical);

        const uint8_t r4[] = { 0x02, lo, hi, 0x01 };
        ev = KKGoogleDecodeHIDReport(0x02, r4, sizeof(r4));
        assert(ev.handled && ev.canonicalButton == kConsumerTable[i].canonical);
    }

    /* Releases for 2B, 3B, 4B */
    const uint8_t r2_rel[] = { 0x00, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x02, r2_rel, sizeof(r2_rel));
    assert(ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r3_rel[] = { 0x02, 0x00, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x02, r3_rel, sizeof(r3_rel));
    assert(ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r4_rel[] = { 0x02, 0x00, 0x00, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x02, r4_rel, sizeof(r4_rel));
    assert(ev.handled && ev.canonicalButton == 0x00);

    /* Unmapped non-zero Consumer usages -> unhandled */
    const uint8_t r2_unmapped[] = { 0x30, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x02, r2_unmapped, sizeof(r2_unmapped));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r3_unmapped[] = { 0x02, 0xFF, 0x0F };
    ev = KKGoogleDecodeHIDReport(0x02, r3_unmapped, sizeof(r3_unmapped));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    const uint8_t r4_unmapped[] = { 0x02, 0xCD, 0x00, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x02, r4_unmapped, sizeof(r4_unmapped));
    assert(!ev.handled && ev.canonicalButton == 0x00);

    /* Malformed prefixes or lengths on Report ID 0x02 */
    const uint8_t r1_short[] = { 0x02 };
    ev = KKGoogleDecodeHIDReport(0x02, r1_short, sizeof(r1_short));
    assert(!ev.handled);

    const uint8_t r3_bad_prefix[] = { 0x99, 0x42, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x02, r3_bad_prefix, sizeof(r3_bad_prefix));
    assert(!ev.handled);

    const uint8_t r4_bad_prefix[] = { 0x01, 0x42, 0x00, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x02, r4_bad_prefix, sizeof(r4_bad_prefix));
    assert(!ev.handled);

    const uint8_t r5_long[] = { 0x02, 0x42, 0x00, 0x00, 0x00 };
    ev = KKGoogleDecodeHIDReport(0x02, r5_long, sizeof(r5_long));
    assert(!ev.handled);

    /* Other Report IDs -> unhandled */
    const uint8_t other[] = { 0x03, 0x42, 0x00 };
    assert(!KKGoogleDecodeHIDReport(0x00, other, sizeof(other)).handled);
    assert(!KKGoogleDecodeHIDReport(0x03, other, sizeof(other)).handled);
    assert(!KKGoogleDecodeHIDReport(0x04, other, sizeof(other)).handled);
    assert(!KKGoogleDecodeHIDReport(0xFF, other, sizeof(other)).handled);
}

static void test_atvv_parse_capabilities(void) {
    KKATVVCapabilities caps;

    /* ATVV v0.4 (9B): both 8k & 16k -> selects 0x02 (16 kHz) */
    const uint8_t v04_16k[] = { 0x0B, 0x00, 0x04, 0x00, 0x03, 0x00, 0x86, 0x00, 0x14 };
    assert(KKATVVParseCapabilities(v04_16k, sizeof(v04_16k), &caps));
    assert(caps.version == 0x0004);
    assert(caps.supportedCodecs == 0x03);
    assert(caps.selectedCodec == 0x02);
    assert(caps.assistantModel == 0x00);
    assert(caps.frameSize == 134);
    assert(caps.sampleRate == 16000);

    /* ATVV v0.4 (9B): 8k only -> selects 0x01 (8 kHz) */
    const uint8_t v04_8k[] = { 0x0B, 0x00, 0x04, 0x00, 0x01, 0x00, 0x80, 0x00, 0x14 };
    assert(KKATVVParseCapabilities(v04_8k, sizeof(v04_8k), &caps));
    assert(caps.version == 0x0004);
    assert(caps.supportedCodecs == 0x01);
    assert(caps.selectedCodec == 0x01);
    assert(caps.assistantModel == 0x00);
    assert(caps.frameSize == 128);
    assert(caps.sampleRate == 8000);

    /* ATVV v1.0 (7B) */
    const uint8_t v10_7b[] = { 0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xA0 };
    assert(KKATVVParseCapabilities(v10_7b, sizeof(v10_7b), &caps));
    assert(caps.version == 0x0100);
    assert(caps.supportedCodecs == 0x02);
    assert(caps.selectedCodec == 0x02);
    assert(caps.assistantModel == 0x03);
    assert(caps.frameSize == 160);
    assert(caps.sampleRate == 16000);

    /* ATVV v1.0 (9B) */
    const uint8_t v10_9b[] = { 0x0B, 0x01, 0x00, 0x03, 0x03, 0x00, 0xA0, 0x01, 0x00 };
    assert(KKATVVParseCapabilities(v10_9b, sizeof(v10_9b), &caps));
    assert(caps.version == 0x0100);
    assert(caps.supportedCodecs == 0x03);
    assert(caps.selectedCodec == 0x02);
    assert(caps.assistantModel == 0x03);
    assert(caps.frameSize == 160);
    assert(caps.sampleRate == 16000);

    /* ATVV v1.0 (10B with trailing byte 0x1A, frameSize = 240) */
    const uint8_t v10_10b[] = { 0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF0, 0x01, 0x00, 0x1A };
    assert(KKATVVParseCapabilities(v10_10b, sizeof(v10_10b), &caps));
    assert(caps.version == 0x0100);
    assert(caps.supportedCodecs == 0x02);
    assert(caps.selectedCodec == 0x02);
    assert(caps.assistantModel == 0x03);
    assert(caps.frameSize == 240);
    assert(caps.sampleRate == 16000);

    /* ATVV v1.0 8 kHz fallback + frameSize boundary 1 and 512 */
    const uint8_t v10_min_frame[] = { 0x0B, 0x01, 0x00, 0x01, 0x01, 0x00, 0x01 };
    assert(KKATVVParseCapabilities(v10_min_frame, sizeof(v10_min_frame), &caps));
    assert(caps.selectedCodec == 0x01 && caps.sampleRate == 8000 && caps.frameSize == 1);

    const uint8_t v10_max_frame[] = { 0x0B, 0x01, 0x00, 0x02, 0x03, 0x02, 0x00 };
    assert(KKATVVParseCapabilities(v10_max_frame, sizeof(v10_max_frame), &caps));
    assert(caps.frameSize == 512);

    /* Invalid packets */
    assert(!KKATVVParseCapabilities(NULL, 9, &caps));
    assert(!KKATVVParseCapabilities(v10_9b, sizeof(v10_9b), NULL));

    const uint8_t wrong_opcode[] = { 0x0A, 0x01, 0x00, 0x02, 0x03, 0x00, 0xA0 };
    assert(!KKATVVParseCapabilities(wrong_opcode, sizeof(wrong_opcode), &caps));

    const uint8_t short_v10[] = { 0x0B, 0x01, 0x00, 0x02, 0x03, 0x00 };
    assert(!KKATVVParseCapabilities(short_v10, sizeof(short_v10), &caps));

    const uint8_t short_v04[] = { 0x0B, 0x00, 0x04, 0x00, 0x03, 0x00, 0x86, 0x00 };
    assert(!KKATVVParseCapabilities(short_v04, sizeof(short_v04), &caps));

    const uint8_t bad_version[] = { 0x0B, 0x02, 0x00, 0x02, 0x03, 0x00, 0xA0, 0x00, 0x00 };
    assert(!KKATVVParseCapabilities(bad_version, sizeof(bad_version), &caps));

    const uint8_t zero_frame[] = { 0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0x00 };
    assert(!KKATVVParseCapabilities(zero_frame, sizeof(zero_frame), &caps));

    const uint8_t huge_frame[] = { 0x0B, 0x01, 0x00, 0x02, 0x03, 0x02, 0x01 };
    assert(!KKATVVParseCapabilities(huge_frame, sizeof(huge_frame), &caps));

    const uint8_t no_codec[] = { 0x0B, 0x01, 0x00, 0x00, 0x03, 0x00, 0xA0 };
    assert(!KKATVVParseCapabilities(no_codec, sizeof(no_codec), &caps));

    const uint8_t unsupported_codec[] = { 0x0B, 0x01, 0x00, 0x04, 0x03, 0x00, 0xA0 };
    assert(!KKATVVParseCapabilities(unsupported_codec, sizeof(unsupported_codec), &caps));
}

static void test_name_matching_and_exclusions(void) {
    /* Excluded non-Google remotes MUST always be rejected */
    const char *excluded[] = {
        "Xiaomi Remote",
        "XIAOMI_Voice_Remote",
        "Mi RC",
        "mi-rc-2",
        "Mi Remote",
        "Siri Remote",
        "Apple TV Remote",
        "Apple Remote",
        "Fire TV Voice Remote",
        "Roku Voice Remote",
        "NVIDIA Shield Remote",
        "Shield TV Remote",
    };
    for (size_t i = 0; i < sizeof(excluded) / sizeof(excluded[0]); i++) {
        assert(KKGoogleNameIsExcludedNonGoogleRemote(excluded[i]));
        assert(KKGoogleMatchModelFamilyByName(excluded[i]) == KKGoogleModelFamilyUnknown);
    }

    /* G9N9N family */
    assert(KKGoogleMatchModelFamilyByName("Chromecast") == KKGoogleModelFamilyG9N9N);
    assert(KKGoogleMatchModelFamilyByName("Chromecast Remote") == KKGoogleModelFamilyG9N9N);
    assert(KKGoogleMatchModelFamilyByName("Chromecast_Voice-Remote") == KKGoogleModelFamilyG9N9N);
    assert(KKGoogleMatchModelFamilyByName("Chromecast 遥控器") == KKGoogleModelFamilyG9N9N);
    assert(KKGoogleMatchModelFamilyByName("G9N9N Voice") == KKGoogleModelFamilyG9N9N);

    /* GY3LE (Google TV Streamer) family */
    assert(KKGoogleMatchModelFamilyByName("GY3LE") == KKGoogleModelFamilyGY3LE);
    assert(KKGoogleMatchModelFamilyByName("Google TV Streamer Remote") == KKGoogleModelFamilyGY3LE);
    assert(KKGoogleMatchModelFamilyByName("google_tv_streamer") == KKGoogleModelFamilyGY3LE);
    assert(KKGoogleMatchModelFamilyByName("Streamer Remote") == KKGoogleModelFamilyGY3LE);

    /* Generic Google TV */
    assert(KKGoogleMatchModelFamilyByName("Google TV Remote") == KKGoogleModelFamilyGoogleTVGeneric);

    /* Android TV lookalikes */
    assert(KKGoogleMatchModelFamilyByName("Remote G10") == KKGoogleModelFamilyAndroidTVG10);
    assert(KKGoogleMatchModelFamilyByName("RemoteG10") == KKGoogleModelFamilyAndroidTVG10);
    assert(KKGoogleMatchModelFamilyByName("G10S Pro") == KKGoogleModelFamilyAndroidTVG10);
    assert(KKGoogleMatchModelFamilyByName("G20S PRO BLE") == KKGoogleModelFamilyAndroidTVG20S);
    assert(KKGoogleMatchModelFamilyByName("UR02") == KKGoogleModelFamilyAndroidTVUR02);
    assert(KKGoogleMatchModelFamilyByName("UR02 Voice Remote") == KKGoogleModelFamilyAndroidTVUR02);
    assert(KKGoogleMatchModelFamilyByName("ATV Remote") == KKGoogleModelFamilyAndroidTVATVV);
    assert(KKGoogleMatchModelFamilyByName("Android TV Remote") == KKGoogleModelFamilyAndroidTVATVV);
    assert(KKGoogleMatchModelFamilyByName("Voice Remote") == KKGoogleModelFamilyAndroidTVATVV);

    /* Non-matching unrelated devices */
    assert(KKGoogleMatchModelFamilyByName("Logitech G102") == KKGoogleModelFamilyUnknown);
    assert(KKGoogleMatchModelFamilyByName("Magic Keyboard") == KKGoogleModelFamilyUnknown);
    assert(KKGoogleMatchModelFamilyByName("Keychron K2") == KKGoogleModelFamilyUnknown);
    assert(KKGoogleMatchModelFamilyByName("TV Remote") == KKGoogleModelFamilyUnknown);
    assert(KKGoogleMatchModelFamilyByName("") == KKGoogleModelFamilyUnknown);
    assert(KKGoogleMatchModelFamilyByName(NULL) == KKGoogleModelFamilyUnknown);
}

static void test_dis_pnp_and_detailed_profiles(void) {
    /* Valid 7-byte USB-IF PnP ID: 18D1:9450 rev 0x0110 */
    KKGoogleDISPnPID pnp;
    const uint8_t pnp_0110[] = { 0x02, 0xD1, 0x18, 0x50, 0x94, 0x10, 0x01 };
    assert(KKGoogleParseDISPnPID(pnp_0110, sizeof(pnp_0110), &pnp));
    assert(pnp.vendorIdSource == 0x02);
    assert(pnp.vendorId == 0x18D1);
    assert(pnp.productId == 0x9450);
    assert(pnp.productVersion == 0x0110);

    /* Valid 7-byte BT SIG PnP ID: 18D1:9450 rev 0x011B */
    const uint8_t pnp_011b[] = { 0x01, 0xD1, 0x18, 0x50, 0x94, 0x1B, 0x01 };
    assert(KKGoogleParseDISPnPID(pnp_011b, sizeof(pnp_011b), &pnp));
    assert(pnp.vendorIdSource == 0x01);
    assert(pnp.productVersion == 0x011B);

    /* Invalid PnP payloads */
    const uint8_t pnp_short[] = { 0x02, 0xD1, 0x18, 0x50, 0x94, 0x10 };
    const uint8_t pnp_bad_src[] = { 0x00, 0xD1, 0x18, 0x50, 0x94, 0x10, 0x01 };
    assert(!KKGoogleParseDISPnPID(pnp_short, sizeof(pnp_short), &pnp));
    assert(!KKGoogleParseDISPnPID(pnp_bad_src, sizeof(pnp_bad_src), &pnp));
    assert(!KKGoogleParseDISPnPID(NULL, 7, &pnp));

    /* Batch 1: 0x0110 / FW 26.2 (native) */
    KKGoogleRemoteProfile p = KKGoogleClassifyRemoteProfile(
        0x18D1, 0x9450, 0x0110, "Chromecast Remote", "Google Inc.", "A0", "26.2", false, 160, true);
    assert(p.modelFamily == KKGoogleModelFamilyG9N9N);
    assert(strcmp(KKGoogleModelFamilyName(p.modelFamily), "g9n9n") == 0);
    assert(p.detailedVariant == KKGoogleDetailedVariantG9N9NNative26_2);
    assert(strcmp(KKGoogleDetailedVariantName(p.detailedVariant), "g9n9n_native_26_2") == 0);
    assert(!p.requiresBtleLogRecovery);
    assert(p.shouldSeizeHID);
    assert(!p.usesDelayedHostOpenATVV);

    /* Batch 2: DIS A0 / FW 26.7 (short 1B Report ID 1 -> requires BTLE recovery) */
    p = KKGoogleClassifyRemoteProfile(
        0x18D1, 0x9450, 0x0000, "Chromecast Remote", "Google Inc.", "A0", "26.7", false, 160, true);
    assert(p.modelFamily == KKGoogleModelFamilyG9N9N);
    assert(p.detailedVariant == KKGoogleDetailedVariantG9N9NShort26_7);
    assert(strcmp(KKGoogleDetailedVariantName(p.detailedVariant), "g9n9n_short_26_7") == 0);
    assert(p.requiresBtleLogRecovery);

    /* Batch 3: 0x0110 / FW 26.0 (short 1B Report ID 1 -> requires BTLE recovery) */
    p = KKGoogleClassifyRemoteProfile(
        0x18D1, 0x9450, 0x0110, "Chromecast Remote", "Google Inc.", "A0", "26.0", false, 160, true);
    assert(p.modelFamily == KKGoogleModelFamilyG9N9N);
    assert(p.detailedVariant == KKGoogleDetailedVariantG9N9NShort26_0);
    assert(strcmp(KKGoogleDetailedVariantName(p.detailedVariant), "g9n9n_short_26_0") == 0);
    assert(p.requiresBtleLogRecovery);

    /* Batch 4: 0x011B / zhuhai_jieli */
    p = KKGoogleClassifyRemoteProfile(
        0x18D1, 0x9450, 0x011B, "Chromecast Remote", "zhuhai_jieli", "hid_mouse", "0.0.1", true, 247, true);
    assert(p.modelFamily == KKGoogleModelFamilyG9N9N);
    assert(p.detailedVariant == KKGoogleDetailedVariantG9N9NJieLi011B);
    assert(strcmp(KKGoogleDetailedVariantName(p.detailedVariant), "g9n9n_jieli_011b") == 0);
    assert(p.requiresBtleLogRecovery);
    assert(!p.shouldSeizeHID);
    assert(p.usesDelayedHostOpenATVV);
    assert(p.hasShortTapDelayedStopQuirk);
    assert(p.hasSilent60sCutoffQuirk);

    /* Pre-DIS 0x0110 and Generic G9N9N */
    p = KKGoogleClassifyRemoteProfile(
        0x18D1, 0x9450, 0x0110, "Chromecast Remote", "Google Inc.", NULL, NULL, false, 0, false);
    assert(p.detailedVariant == KKGoogleDetailedVariantG9N9N0110);
    assert(strcmp(KKGoogleDetailedVariantName(p.detailedVariant), "g9n9n_0110") == 0);
    assert(!p.requiresBtleLogRecovery);
    assert(p.shouldSeizeHID);

    p = KKGoogleClassifyRemoteProfile(
        0x18D1, 0x9450, 0x0200, "Chromecast Remote", NULL, NULL, NULL, false, 0, false);
    assert(p.detailedVariant == KKGoogleDetailedVariantG9N9NGeneric);
    assert(strcmp(KKGoogleDetailedVariantName(p.detailedVariant), "g9n9n_generic") == 0);
    assert(!p.shouldSeizeHID);

    /* GY3LE (Google TV Streamer Voice Remote) */
    p = KKGoogleClassifyRemoteProfile(
        0x18D1, 0x9500, 0x0100, "Google TV Streamer Remote", "Google", "GY3LE", "1.0", false, 160, true);
    assert(p.modelFamily == KKGoogleModelFamilyGY3LE);
    assert(strcmp(KKGoogleModelFamilyName(p.modelFamily), "gy3le") == 0);
    assert(p.detailedVariant == KKGoogleDetailedVariantGY3LEStreamer);
    assert(strcmp(KKGoogleDetailedVariantName(p.detailedVariant), "gy3le_streamer") == 0);
    assert(!p.shouldSeizeHID);
    assert(!p.requiresBtleLogRecovery);

    /* G10 / G20S / UR02 / Generic ATVV */
    p = KKGoogleClassifyRemoteProfile(0x2B54, 0x1600, 0x0100, "Remote G10", NULL, NULL, NULL, false, 160, true);
    assert(p.modelFamily == KKGoogleModelFamilyAndroidTVG10);
    assert(strcmp(KKGoogleModelFamilyName(p.modelFamily), "android_tv_g10") == 0);
    assert(strcmp(KKGoogleDetailedVariantName(p.detailedVariant), "android_tv_generic") == 0);
    assert(!p.shouldSeizeHID);

    p = KKGoogleClassifyRemoteProfile(0x0000, 0x0000, 0x0000, "G20S PRO BLE", NULL, NULL, NULL, false, 160, true);
    assert(p.modelFamily == KKGoogleModelFamilyAndroidTVG20S);
    assert(strcmp(KKGoogleModelFamilyName(p.modelFamily), "android_tv_g20s") == 0);

    p = KKGoogleClassifyRemoteProfile(0x0000, 0x0000, 0x0000, "UR02", NULL, NULL, NULL, false, 160, true);
    assert(p.modelFamily == KKGoogleModelFamilyAndroidTVUR02);
    assert(strcmp(KKGoogleModelFamilyName(p.modelFamily), "android_tv_ur02") == 0);

    p = KKGoogleClassifyRemoteProfile(0x0000, 0x0000, 0x0000, "Custom Remote", NULL, NULL, NULL, false, 160, true);
    assert(p.modelFamily == KKGoogleModelFamilyAndroidTVATVV);
    assert(strcmp(KKGoogleModelFamilyName(p.modelFamily), "android_tv_atvv") == 0);

    /* HID dynamic matching safety */
    assert(KKGoogleHIDDeviceShouldMatch(0x18D1, 0x9450, "Chromecast Remote", "Google", "BluetoothLowEnergy", true));
    assert(KKGoogleHIDDeviceShouldMatch(0x18D1, 0x9500, "GY3LE", "Google", "BluetoothLowEnergy", true));
    assert(KKGoogleHIDDeviceShouldMatch(0x18D1, 0x9501, NULL, "Google", "BluetoothLowEnergy", true));
    assert(!KKGoogleHIDDeviceShouldMatch(0x18D1, 0x5026, "Titan Security Key", "Google", "USB", true));
    assert(KKGoogleHIDDeviceShouldMatch(0x1234, 0x5678, "Remote G10", "Vendor", "BluetoothLowEnergy", true));
    assert(KKGoogleHIDDeviceShouldMatch(0x1234, 0x5678, "G20S PRO BLE", "Vendor", "BluetoothLowEnergy", true));
    assert(KKGoogleHIDDeviceShouldMatch(0x1234, 0x5678, "UR02", "Vendor", "BluetoothLowEnergy", true));
    assert(!KKGoogleHIDDeviceShouldMatch(0x05AC, 0x026C, "Apple Internal Keyboard", "Apple", "SPI", true));
    assert(!KKGoogleHIDDeviceShouldMatch(0x004C, 0x0269, "Magic Keyboard", "Apple", "Bluetooth", true));
    assert(!KKGoogleHIDDeviceShouldMatch(0x004C, 0x0314, "Siri Remote", "Apple", "BluetoothLowEnergy", true));
    assert(!KKGoogleHIDDeviceShouldMatch(0x2717, 0x32B9, "Xiaomi Mi Remote", "Xiaomi", "BluetoothLowEnergy", true));
    assert(!KKGoogleHIDDeviceShouldMatch(0x1949, 0x0414, "Fire TV Voice Remote", "Amazon", "BluetoothLowEnergy", true));
    assert(!KKGoogleHIDDeviceShouldMatch(0x046D, 0xC534, "Logitech G102", "Logitech", "USB", true));
}

int main(void) {
    test_variant_classification();
    test_usage_mappings();
    test_hid_report_id_01();
    test_hid_report_id_02_and_others();
    test_atvv_parse_capabilities();
    test_name_matching_and_exclusions();
    test_dis_pnp_and_detailed_profiles();
    puts("PASS: GoogleRemoteProfiles (all G9N9N batches, GY3LE, G10/G20S/UR02, exclusions, DIS PnP, HID matching, reports 0x01/0x02, ATVV CAPS v0.4/v1.0)");
    return 0;
}
