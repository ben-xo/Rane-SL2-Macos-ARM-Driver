/* plugin/engine/volume.inc.m: the output volume and mute controls: their levels, the gain ProcessMix applies, and
   their properties (vol_index .. vol_set_property), the same in the three SL drivers (tools/shared.txt). The
   driver's plugin/<BOX>Device.m includes it after the globals it uses (g_host, g_sr, g_vol_applied, g_vol_db,
   g_vol_gain, g_vol_mtx, g_vol_mute) and the box's own sizes and tables: NCH, the object IDs kObjDevice and
   kObjMute, kVolObjs, kVolNames, VOL_MIN_DB, VOL_MAX_DB and VOL_RAMP_MS. It isn't built on its own: it is part of the driver's one translation unit, so
   its functions stay static and are inlined as the compiler sees fit. The driver's engine doc describes this code,
   and its bug catalogue has its history. */

/* Which level a volume control sets (0 = master, 1..NCH = channel), or -1 if oid is not one. */
static int vol_index(AudioObjectID oid) {
    for (int i = 0; i <= NCH; i++) if (kVolObjs[i] == oid) return i;
    return -1;
}
static bool vol_is_control(AudioObjectID oid) { return oid == kObjMute || vol_index(oid) >= 0; }

/* Slider position (the scalar, 0..1) and level, by CoreAudio's standard volume curve (its "2 over 1"
   transfer function): the scalar is the square of the level's position in the dB range. The Mac's
   built-in output and Apple-driven USB interfaces follow it, so the slider and the volume keys feel
   the same here as there: half-way is about -19 dB, not half the dB range. */
static float vol_scalar_to_db(float s) {
    if (!isfinite(s) || s < 0) s = 0; else if (s > 1) s = 1;
    return VOL_MIN_DB + sqrtf(s) * (VOL_MAX_DB - VOL_MIN_DB);
}
static float vol_db_to_scalar(float db) {
    if (!isfinite(db) || db <= VOL_MIN_DB) return 0;
    if (db >= VOL_MAX_DB) return 1;
    float x = (db - VOL_MIN_DB) / (VOL_MAX_DB - VOL_MIN_DB);
    return x * x;
}
/* A level's linear gain; the bottom of the range is silence. */
static float vol_db_to_gain(float db) { return db <= VOL_MIN_DB ? 0.0f : powf(10.0f, db / 20.0f); }

/* Recompute each channel's gain after a change of level or mute. */
static void vol_update_gain(void) {
    float master = atomic_load(&g_vol_mute) ? 0.0f : vol_db_to_gain(atomic_load(&g_vol_db[0]));
    for (int ch = 0; ch < NCH; ch++)
        atomic_store(&g_vol_gain[ch], master * vol_db_to_gain(atomic_load(&g_vol_db[1 + ch])));
}

/* Tell the HAL's clients that a volume control's value (both its scalar and dB forms) or the mute
   control's value changed. */
static void vol_notify(AudioObjectID oid) {
    if (!g_host) return;
    if (oid == kObjMute) {
        AudioObjectPropertyAddress mute = { kAudioBooleanControlPropertyValue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        g_host->PropertiesChanged(g_host, kObjMute, 1, &mute);
    } else {
        AudioObjectPropertyAddress vol[2] = {
            { kAudioLevelControlPropertyScalarValue,  kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
            { kAudioLevelControlPropertyDecibelValue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
        };
        g_host->PropertiesChanged(g_host, oid, 2, vol);
    }
}

/* ProcessMix, on the IO thread: scale each channel of the mix by its gain. A channel at unity gain
   is not touched. A change of gain ramps at a fixed rate (VOL_RAMP_MS for the full range), carrying
   on into the next cycles if need be, so a step doesn't click whatever the IO buffer size. */
static void vol_process_mix(float *buf, UInt32 frames) {
    /* Each channel's target and current gain; nothing to do if every channel is steady at unity. */
    float target[NCH], g[NCH];
    bool unity = true, ramping = false;
    for (int ch = 0; ch < NCH; ch++) {
        target[ch] = atomic_load_explicit(&g_vol_gain[ch], memory_order_relaxed);
        g[ch] = atomic_load_explicit(&g_vol_applied[ch], memory_order_relaxed);
        if (g[ch] != target[ch]) ramping = true;
        if (g[ch] != 1.0f || target[ch] != 1.0f) unity = false;
    }
    if (unity) return;

    /* Steady: one gain per channel, in a single pass. */
    if (!ramping) {
        for (UInt32 f = 0; f < frames; f++)
            for (int ch = 0; ch < NCH; ch++) buf[f * NCH + ch] *= target[ch];
        return;
    }
    /* Ramping: each channel moves towards its target by at most one step per frame. */
    float step = 1000.0f / (VOL_RAMP_MS * (float)g_sr);
    for (UInt32 f = 0; f < frames; f++)
        for (int ch = 0; ch < NCH; ch++) {
            g[ch] = g[ch] < target[ch] ? fminf(g[ch] + step, target[ch]) : fmaxf(g[ch] - step, target[ch]);
            buf[f * NCH + ch] *= g[ch];
        }
    for (int ch = 0; ch < NCH; ch++) atomic_store_explicit(&g_vol_applied[ch], g[ch], memory_order_relaxed);
}

/* A new stream starts at the current gains rather than ramping from where the last one ended. */
static void vol_snap(void) {
    for (int ch = 0; ch < NCH; ch++) atomic_store(&g_vol_applied[ch], atomic_load(&g_vol_gain[ch]));
}

/* The volume and mute controls' properties. */
static UInt32 vol_property_size(AudioObjectID oid, AudioObjectPropertySelector s) {
    switch (s) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:              return sizeof(AudioClassID);
        case kAudioObjectPropertyOwner:              return sizeof(AudioObjectID);
        case kAudioObjectPropertyOwnedObjects:       return 0;
        case kAudioObjectPropertyName:               return sizeof(CFStringRef);
        case kAudioControlPropertyScope:             return sizeof(AudioObjectPropertyScope);
        case kAudioControlPropertyElement:           return sizeof(AudioObjectPropertyElement);
    }
    if (vol_index(oid) >= 0) switch (s) {
        case kAudioLevelControlPropertyScalarValue:
        case kAudioLevelControlPropertyDecibelValue:
        case kAudioLevelControlPropertyConvertScalarToDecibels:
        case kAudioLevelControlPropertyConvertDecibelsToScalar: return sizeof(Float32);
        case kAudioLevelControlPropertyDecibelRange:            return sizeof(AudioValueRange);
    }
    if (oid == kObjMute && s == kAudioBooleanControlPropertyValue) return sizeof(UInt32);
    return UINT32_MAX;   /* not a property of this control */
}

static bool vol_has_property(AudioObjectID oid, AudioObjectPropertySelector s) {
    return vol_property_size(oid, s) != UINT32_MAX;
}

static bool vol_property_settable(AudioObjectID oid, AudioObjectPropertySelector s) {
    return (vol_index(oid) >= 0 && (s == kAudioLevelControlPropertyScalarValue || s == kAudioLevelControlPropertyDecibelValue)) ||
           (oid == kObjMute && s == kAudioBooleanControlPropertyValue);
}

static OSStatus vol_get_property(AudioObjectID oid, AudioObjectPropertySelector s, UInt32 inSize, UInt32 *outSize, void *outData) {
    UInt32 need = vol_property_size(oid, s);
    if (need == UINT32_MAX) return kAudioHardwareUnknownPropertyError;
    if (inSize < need) return kAudioHardwareBadPropertySizeError;
    *outSize = need;
    int v = vol_index(oid);   /* -1 for the mute control */
    switch (s) {
        case kAudioObjectPropertyBaseClass:
            *(AudioClassID*)outData = v >= 0 ? kAudioLevelControlClassID : kAudioBooleanControlClassID; return 0;
        case kAudioObjectPropertyClass:
            *(AudioClassID*)outData = v >= 0 ? kAudioVolumeControlClassID : kAudioMuteControlClassID; return 0;
        case kAudioObjectPropertyOwner: *(AudioObjectID*)outData = kObjDevice; return 0;
        case kAudioObjectPropertyOwnedObjects: return 0;
        case kAudioObjectPropertyName: *(CFStringRef*)outData = v >= 0 ? kVolNames[v] : CFSTR("Output Mute"); return 0;
        case kAudioControlPropertyScope: *(AudioObjectPropertyScope*)outData = kAudioObjectPropertyScopeOutput; return 0;
        case kAudioControlPropertyElement: *(AudioObjectPropertyElement*)outData = v > 0 ? (UInt32)v : kAudioObjectPropertyElementMain; return 0;
        case kAudioLevelControlPropertyScalarValue: *(Float32*)outData = vol_db_to_scalar(atomic_load(&g_vol_db[v])); return 0;
        case kAudioLevelControlPropertyDecibelValue: *(Float32*)outData = atomic_load(&g_vol_db[v]); return 0;
        case kAudioLevelControlPropertyDecibelRange: {
            AudioValueRange *r = (AudioValueRange*)outData;
            r->mMinimum = VOL_MIN_DB; r->mMaximum = VOL_MAX_DB;
            return 0;
        }
        /* The conversions take their input in the output buffer. */
        case kAudioLevelControlPropertyConvertScalarToDecibels: *(Float32*)outData = vol_scalar_to_db(*(Float32*)outData); return 0;
        case kAudioLevelControlPropertyConvertDecibelsToScalar: *(Float32*)outData = vol_db_to_scalar(*(Float32*)outData); return 0;
        case kAudioBooleanControlPropertyValue: *(UInt32*)outData = atomic_load(&g_vol_mute) ? 1 : 0; return 0;
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus vol_set_property(AudioObjectID oid, AudioObjectPropertySelector s, UInt32 inSize, const void *inData) {
    if (!vol_property_settable(oid, s)) return kAudioHardwareUnsupportedOperationError;
    if (!inData || inSize < vol_property_size(oid, s)) return kAudioHardwareBadPropertySizeError;
    int v = vol_index(oid);
    if (v >= 0 && !isfinite(*(const Float32*)inData)) return kAudioHardwareIllegalOperationError;
    /* Store the new level or mute and recompute the gains as one step. */
    bool changed;
    pthread_mutex_lock(&g_vol_mtx);
    if (v >= 0) {
        Float32 x = *(const Float32*)inData;
        float db = s == kAudioLevelControlPropertyScalarValue ? vol_scalar_to_db(x)
                 : (x < VOL_MIN_DB ? VOL_MIN_DB : x > VOL_MAX_DB ? VOL_MAX_DB : x);
        changed = db != atomic_load(&g_vol_db[v]);
        atomic_store(&g_vol_db[v], db);
    } else {
        bool mute = *(const UInt32*)inData != 0;
        changed = mute != atomic_load(&g_vol_mute);
        atomic_store(&g_vol_mute, mute);
    }
    if (changed) vol_update_gain();
    pthread_mutex_unlock(&g_vol_mtx);
    if (changed) vol_notify(oid);
    return 0;
}
