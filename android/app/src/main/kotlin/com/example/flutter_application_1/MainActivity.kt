package com.example.flutter_application_1

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothA2dp
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioMixerAttributes
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.audiofx.AudioEffect
import android.media.audiofx.BassBoost
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.LoudnessEnhancer
import android.media.audiofx.Virtualizer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import android.util.Size
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.nio.charset.Charset
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    private val logTag = "Melodista"
    private val localChannelName = "melodia/local_audio"
    private val dspChannelName = "melodia/dsp"
    private val permRequestCode = 4102
    private val btPermRequestCode = 4103
    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingBtPermResult: MethodChannel.Result? = null
    private val ioExecutor = Executors.newFixedThreadPool(3)

    private var dspChannel: MethodChannel? = null
    private var audioDeviceCallback: AudioDeviceCallback? = null
    private var a2dpProxy: BluetoothA2dp? = null
    private var cachedBtCodecLabel: String = ""

    private var boundSessionId: Int = 0
    private var lastKnownSessionId: Int = 0
    private var bassBoost: BassBoost? = null
    private var virtualizer: Virtualizer? = null
    private var loudnessEnhancer: LoudnessEnhancer? = null
    private var dynamicsProcessing: DynamicsProcessing? = null

    private var bitPerfectMode: String = "off"
    private var bitPerfectEnabled: Boolean = false
    private var bitPerfectActive: Boolean = false
    private var bitPerfectMixerActive: Boolean = false
    private var lastAppliedMixerRate: Int = 0
    private var lastAppliedMixerEnc: Int = AudioFormat.ENCODING_INVALID
    private var lastAppliedBitPerfect: Boolean = false
    private var lastAppliedMixerDeviceId: Int = -1
    private var lastAppliedMixerActive: Boolean = false
    private var lastAppliedMixerFormatLabel: String = "Auto"
    private var lastTrackSampleRate: Int = 44100
    private var lastSampleRateMode: String = "variable"
    private var lastTargetSampleRate: Int = 0
    private var lastBitDepth: Int = 0
    private var lastUpsampleMode: String = "off"
    private var lastBypassSystemEffects: Boolean = false
    private var lastDriverMode: String = "hires_direct"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setHighRefreshRate(true)
        initBluetoothA2dpObserver()
    }

    override fun onDestroy() {
        releaseDsp()
        unregisterAudioCallback()
        try {
            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val proxy = a2dpProxy
            if (proxy != null) bm?.adapter?.closeProfileProxy(BluetoothProfile.A2DP, proxy)
        } catch (e: Exception) {
            Log.d(logTag, "Failed to close Bluetooth A2DP proxy", e)
        }
        super.onDestroy()
    }

    private fun setHighRefreshRate(enabled: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            @Suppress("DEPRECATION")
            val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else windowManager.defaultDisplay
            val modes = display?.supportedModes ?: return
            val current = display.mode
            val sameRes = modes.filter {
                it.physicalWidth == current.physicalWidth &&
                    it.physicalHeight == current.physicalHeight
            }
            val target = if (enabled) {
                sameRes.maxByOrNull { it.refreshRate }
            } else {
                sameRes.firstOrNull { it.refreshRate in 59f..61f } ?: sameRes.minByOrNull { it.refreshRate }
            }
            if (target != null) {
                val params = window.attributes
                params.preferredDisplayModeId = target.modeId
                window.attributes = params
            }
        } catch (e: Exception) {
            Log.d(logTag, "Failed to set display refresh rate", e)
        }
    }

    private fun setKeepScreenOn(on: Boolean) {
        if (on) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    private fun releaseDsp() {
        try { dynamicsProcessing?.release() } catch (e: Exception) { Log.d(logTag, "release dynamicsProcessing failed", e) }
        try { bassBoost?.release() } catch (e: Exception) { Log.d(logTag, "release bassBoost failed", e) }
        try { virtualizer?.release() } catch (e: Exception) { Log.d(logTag, "release virtualizer failed", e) }
        try { loudnessEnhancer?.release() } catch (e: Exception) { Log.d(logTag, "release loudnessEnhancer failed", e) }
        dynamicsProcessing = null
        bassBoost = null
        virtualizer = null
        loudnessEnhancer = null
        boundSessionId = 0
    }

    private fun bindSession(sessionId: Int) {
        if (bitPerfectEnabled) {
            releaseDsp()
            return
        }
        if (sessionId > 0) lastKnownSessionId = sessionId
        if (sessionId <= 0 || sessionId == boundSessionId) return
        releaseDsp()
        boundSessionId = sessionId
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                val cfg = DynamicsProcessing.Config.Builder(
                    DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                    2,
                    true, 10,
                    false, 0,
                    false, 0,
                    true
                ).build()
                dynamicsProcessing = DynamicsProcessing(0, sessionId, cfg)
            } catch (e: Exception) {
                Log.d(logTag, "DynamicsProcessing init failed for session $sessionId", e)
                dynamicsProcessing = null
            }
        }
        try { bassBoost = BassBoost(0, sessionId) } catch (e: Exception) { Log.d(logTag, "BassBoost init failed", e) }
        try { virtualizer = Virtualizer(0, sessionId) } catch (e: Exception) { Log.d(logTag, "Virtualizer init failed", e) }
        try { loudnessEnhancer = LoudnessEnhancer(sessionId) } catch (e: Exception) { Log.d(logTag, "LoudnessEnhancer init failed", e) }
    }

    private fun applyAmplifierDynamics(call: io.flutter.plugin.common.MethodCall): Boolean {
        if (bitPerfectEnabled) return false
        val sid = call.argument<Int>("sessionId") ?: boundSessionId
        bindSession(sid)

        val eqEnabled = call.argument<Boolean>("eqEnabled") ?: false
        val rawBands = call.argument<List<Number>>("bandGains") ?: emptyList()
        val freqs = call.argument<List<Number>>("bandFreqs") ?: emptyList()
        val preampDb = (call.argument<Number>("preampDb")?.toFloat() ?: 0f).coerceIn(-6f, 15f)

        // Drive positive boost through LoudnessEnhancer for unmistakable, immediate punch on all OEMs
        var usedLoudnessForBoost = false
        try {
            loudnessEnhancer?.let { le ->
                val boostMb = if (preampDb > 0.05f) (preampDb * 100f).toInt().coerceIn(0, 1500) else 0
                le.setTargetGain(boostMb)
                le.enabled = boostMb > 0
                usedLoudnessForBoost = true
            }
        } catch (_: Exception) {
            usedLoudnessForBoost = false
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        val dp = dynamicsProcessing ?: return false

        return try {
            val dpGainDb = if (usedLoudnessForBoost) minOf(preampDb, 0f) else preampDb
            dp.setInputGainbyChannel(0, dpGainDb)
            dp.setInputGainbyChannel(1, dpGainDb)

            // 10-Band ISO PreEQ
            val preEq = dp.getPreEqByChannelIndex(0)
            preEq.isEnabled = eqEnabled
            val count = minOf(10, rawBands.size, freqs.size)
            for (i in 0 until 10) {
                val band = preEq.getBand(i)
                if (eqEnabled && i < count) {
                    val fCur = freqs[i].toFloat().coerceIn(20f, 20000f)
                    val fNext = if (i + 1 < count) freqs[i + 1].toFloat() else 20000f
                    val cutoff = kotlin.math.sqrt(fCur * fNext).coerceIn(fCur, 20000f)
                    band.isEnabled = true
                    band.cutoffFrequency = cutoff
                    band.gain = rawBands[i].toFloat().coerceIn(-12f, 12f)
                } else {
                    band.isEnabled = false
                    band.gain = 0f
                }
            }
            dp.setPreEqAllChannelsTo(preEq)

            // Silent always-on anti-clip limiter when EQ or boost is active
            val protectPeaks = eqEnabled || preampDb > 0.5f
            val lim = dp.getLimiterByChannelIndex(0)
            lim.isEnabled = protectPeaks
            lim.attackTime = 1.5f
            lim.releaseTime = 55f
            lim.ratio = 10f
            lim.threshold = -0.8f
            lim.postGain = 0f
            dp.setLimiterAllChannelsTo(lim)

            dp.enabled = eqEnabled || kotlin.math.abs(dpGainDb) > 0.05f || protectPeaks
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun activeOutputDevice(): AudioDeviceInfo? {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val devices = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        val priority = intArrayOf(
            AudioDeviceInfo.TYPE_USB_DEVICE,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_ACCESSORY,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_BLE_HEADSET,
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
        )
        for (p in priority) {
            val found = devices.firstOrNull { it.type == p }
            if (found != null) return found
        }
        return devices.firstOrNull()
    }

    private fun hasBtPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) ==
                PackageManager.PERMISSION_GRANTED
        } else true
    }

    private fun initBluetoothA2dpObserver() {
        if (!hasBtPermission()) return
        try {
            val bm = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return
            val adapter: BluetoothAdapter = bm.adapter ?: return
            adapter.getProfileProxy(this, object : BluetoothProfile.ServiceListener {
                override fun onServiceConnected(profile: Int, proxy: BluetoothProfile?) {
                    if (profile == BluetoothProfile.A2DP && proxy is BluetoothA2dp) {
                        a2dpProxy = proxy
                        refreshBtCodecLabel()
                    }
                }

                override fun onServiceDisconnected(profile: Int) {
                    if (profile == BluetoothProfile.A2DP) {
                        a2dpProxy = null
                        cachedBtCodecLabel = ""
                    }
                }
            }, BluetoothProfile.A2DP)
        } catch (e: Exception) {
            Log.d(logTag, "Failed to register A2DP observer", e)
        }
    }

    private fun refreshBtCodecLabel(): String {
        if (!hasBtPermission()) return ""
        val proxy = a2dpProxy ?: return cachedBtCodecLabel
        try {
            val devs = proxy.connectedDevices
            val dev = devs.firstOrNull() ?: run {
                cachedBtCodecLabel = ""
                return ""
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val getStatus = BluetoothA2dp::class.java.getMethod(
                    "getCodecStatus",
                    android.bluetooth.BluetoothDevice::class.java
                )
                val status = getStatus.invoke(proxy, dev) ?: return cachedBtCodecLabel
                val getCfg = status.javaClass.getMethod("getCodecConfig")
                val cfg = getCfg.invoke(status) ?: return cachedBtCodecLabel
                val codecType = (cfg.javaClass.getMethod("getCodecType").invoke(cfg) as? Int) ?: -1
                val srFlag = (cfg.javaClass.getMethod("getSampleRate").invoke(cfg) as? Int) ?: 0
                val bpsFlag = (cfg.javaClass.getMethod("getBitsPerSample").invoke(cfg) as? Int) ?: 0

                val codecName = when (codecType) {
                    0 -> "SBC"
                    1 -> "AAC"
                    2 -> "aptX"
                    3 -> "aptX HD"
                    4 -> "LDAC"
                    5 -> "LC3"
                    else -> "BT Audio"
                }
                val srStr = when {
                    (srFlag and 0x01) != 0 -> "44.1k"
                    (srFlag and 0x02) != 0 -> "48k"
                    (srFlag and 0x04) != 0 -> "88.2k"
                    (srFlag and 0x08) != 0 -> "96k"
                    (srFlag and 0x10) != 0 -> "176.4k"
                    (srFlag and 0x20) != 0 -> "192k"
                    else -> ""
                }
                val bitsStr = when {
                    (bpsFlag and 0x01) != 0 -> "16-bit"
                    (bpsFlag and 0x02) != 0 -> "24-bit"
                    (bpsFlag and 0x04) != 0 -> "32-bit"
                    else -> ""
                }
                val parts = listOf(codecName, srStr, bitsStr).filter { it.isNotEmpty() }
                cachedBtCodecLabel = parts.joinToString(" • ")
            }
        } catch (e: Exception) {
            Log.d(logTag, "Failed to read Bluetooth codec status", e)
        }
        return cachedBtCodecLabel
    }

    private fun inspectUsbDac(): UsbDevice? {
        return try {
            val um = getSystemService(Context.USB_SERVICE) as? UsbManager ?: return null
            um.deviceList.values.firstOrNull { dev ->
                dev.deviceClass == UsbConstants.USB_CLASS_AUDIO ||
                    (0 until dev.interfaceCount).any { idx ->
                        dev.getInterface(idx).interfaceClass == UsbConstants.USB_CLASS_AUDIO
                    }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun encodingLabels(encodings: IntArray?): List<String> {
        if (encodings == null || encodings.isEmpty()) return listOf("16-bit")
        val out = mutableListOf<String>()
        if (encodings.contains(AudioFormat.ENCODING_PCM_16BIT)) out.add("16-bit")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            encodings.contains(AudioFormat.ENCODING_PCM_24BIT_PACKED)) {
            out.add("24-bit")
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            encodings.contains(AudioFormat.ENCODING_PCM_32BIT)) {
            out.add("32-bit")
        }
        if (encodings.contains(AudioFormat.ENCODING_PCM_FLOAT)) out.add("Float32")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            (encodings.contains(31) || encodings.contains(32))) {
            out.add("DSD")
        }
        return if (out.isEmpty()) listOf("16-bit") else out
    }

    private fun registerAudioCallback() {
        if (audioDeviceCallback != null) return
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val cb = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                val info = configureBitPerfect(
                    bitPerfectMode,
                    lastTrackSampleRate,
                    lastSampleRateMode,
                    lastTargetSampleRate,
                    lastBitDepth,
                    lastUpsampleMode,
                    lastBypassSystemEffects,
                    lastDriverMode
                )
                dspChannel?.invokeMethod("onOutputChanged", info)
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                val removedIds = removedDevices?.map { it.id }?.toSet() ?: emptySet()
                if (lastAppliedMixerDeviceId != -1 && lastAppliedMixerDeviceId in removedIds) {
                    resetMixerCache()
                }
                val btRemoved = removedDevices?.any {
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                        it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                } == true
                val info = configureBitPerfect(
                    bitPerfectMode,
                    lastTrackSampleRate,
                    lastSampleRateMode,
                    lastTargetSampleRate,
                    lastBitDepth,
                    lastUpsampleMode,
                    lastBypassSystemEffects,
                    lastDriverMode
                )
                dspChannel?.invokeMethod("onOutputChanged", info)
                if (btRemoved) {
                    dspChannel?.invokeMethod("onBtDisconnected", null)
                }
            }
        }
        audioDeviceCallback = cb
        am.registerAudioDeviceCallback(cb, Handler(Looper.getMainLooper()))
    }

    private fun unregisterAudioCallback() {
        val cb = audioDeviceCallback ?: return
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            am.unregisterAudioDeviceCallback(cb)
        } catch (e: Exception) {
            Log.d(logTag, "Failed to unregister audio device callback", e)
        }
        audioDeviceCallback = null
    }

    private fun closeExternalEffects(bypass: Boolean) {
        val sid = if (boundSessionId > 0) boundSessionId else lastKnownSessionId
        if (!bypass || sid <= 0) return
        try {
            val intent = Intent(AudioEffect.ACTION_CLOSE_AUDIO_EFFECT_CONTROL_SESSION).apply {
                putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sid)
                putExtra(AudioEffect.EXTRA_PACKAGE_NAME, packageName)
            }
            sendBroadcast(intent)
        } catch (e: Exception) {
            Log.d(logTag, "Failed to close external audio effect session", e)
        }
    }

    private fun resetMixerCache() {
        lastAppliedMixerRate = 0
        lastAppliedMixerEnc = AudioFormat.ENCODING_INVALID
        lastAppliedBitPerfect = false
        lastAppliedMixerDeviceId = -1
        lastAppliedMixerActive = false
        lastAppliedMixerFormatLabel = "Auto"
    }

    private fun configureBitPerfect(
        mode: String,
        trackSampleRate: Int,
        sampleRateMode: String,
        targetSampleRate: Int,
        bitDepth: Int,
        upsampleMode: String,
        bypassSystemEffects: Boolean,
        driverMode: String
    ): Map<String, Any?> {
        bitPerfectMode = mode
        lastTrackSampleRate = trackSampleRate.coerceAtLeast(8000)
        lastSampleRateMode = sampleRateMode
        lastTargetSampleRate = targetSampleRate
        lastBitDepth = bitDepth
        lastUpsampleMode = upsampleMode
        lastBypassSystemEffects = bypassSystemEffects
        lastDriverMode = driverMode

        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val dev = activeOutputDevice()
        val rates = dev?.sampleRates?.sorted() ?: emptyList()

        // Target sample rate computation
        val baseDesiredSr = when {
            upsampleMode == "max" && rates.isNotEmpty() ->
                rates.filter { it <= 192000 }.maxOrNull() ?: rates.maxOrNull() ?: lastTrackSampleRate
            upsampleMode == "integer" && rates.isNotEmpty() ->
                rates.filter { it >= lastTrackSampleRate && it % lastTrackSampleRate == 0 }
                    .maxOrNull() ?: lastTrackSampleRate
            sampleRateMode == "fixed_44100" -> 44100
            sampleRateMode == "fixed_48000" -> 48000
            sampleRateMode == "fixed_96000" -> 96000
            sampleRateMode == "fixed_192000" -> 192000
            targetSampleRate > 0 -> targetSampleRate
            sampleRateMode == "native" && rates.isNotEmpty() ->
                if (rates.contains(lastTrackSampleRate)) lastTrackSampleRate else rates.first()
            else -> lastTrackSampleRate
        }

        val rateSupportedByDev = rates.isEmpty() || rates.contains(baseDesiredSr)
        val shouldActivateBitPerfect = when (mode) {
            "always" -> true
            "when_possible" -> rateSupportedByDev
            else -> false
        }

        bitPerfectEnabled = shouldActivateBitPerfect
        bitPerfectActive = shouldActivateBitPerfect
        bitPerfectMixerActive = false
        if (bitPerfectEnabled) {
            releaseDsp()
        }
        if (bypassSystemEffects || bitPerfectEnabled) {
            closeExternalEffects(true)
        }

        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()

        var mixerSupported = false
        var activeFormatLabel = if (bitDepth > 0) "${bitDepth}-bit" else "Auto"
        var activeSampleRate = baseDesiredSr

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && dev != null) {
            val devId = dev.id
            try {
                val supported = am.getSupportedMixerAttributes(dev)
                val bitPerfectChoices = supported.filter {
                    it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
                }
                mixerSupported = bitPerfectChoices.isNotEmpty()
                if (shouldActivateBitPerfect && bitPerfectChoices.isNotEmpty()) {
                    val desiredEnc = when (bitDepth) {
                        16 -> AudioFormat.ENCODING_PCM_16BIT
                        24 -> AudioFormat.ENCODING_PCM_24BIT_PACKED
                        32 -> AudioFormat.ENCODING_PCM_32BIT
                        else -> AudioFormat.ENCODING_INVALID
                    }
                    val chosen = bitPerfectChoices.firstOrNull {
                        it.format.sampleRate == baseDesiredSr &&
                            (desiredEnc == AudioFormat.ENCODING_INVALID || it.format.encoding == desiredEnc)
                    } ?: bitPerfectChoices.firstOrNull {
                        it.format.sampleRate == baseDesiredSr
                    } ?: bitPerfectChoices.maxByOrNull { it.format.sampleRate }!!

                    val chosenRate = chosen.format.sampleRate
                    val chosenEnc = chosen.format.encoding
                    val mixerChanged = !lastAppliedBitPerfect ||
                        !lastAppliedMixerActive ||
                        lastAppliedMixerDeviceId != devId ||
                        lastAppliedMixerRate != chosenRate ||
                        lastAppliedMixerEnc != chosenEnc

                    if (mixerChanged) {
                        val applied = am.setPreferredMixerAttributes(attrs, dev, chosen)
                        bitPerfectMixerActive = applied
                        if (applied) {
                            lastAppliedBitPerfect = true
                            lastAppliedMixerActive = true
                            lastAppliedMixerDeviceId = devId
                            lastAppliedMixerRate = chosenRate
                            lastAppliedMixerEnc = chosenEnc
                            lastAppliedMixerFormatLabel = when (chosenEnc) {
                                AudioFormat.ENCODING_PCM_16BIT -> "16-bit"
                                AudioFormat.ENCODING_PCM_24BIT_PACKED -> "24-bit"
                                AudioFormat.ENCODING_PCM_32BIT -> "32-bit"
                                AudioFormat.ENCODING_PCM_FLOAT -> "Float32"
                                else -> activeFormatLabel
                            }
                        } else {
                            resetMixerCache()
                        }
                    } else {
                        bitPerfectMixerActive = lastAppliedMixerActive
                    }
                    if (bitPerfectMixerActive) {
                        activeSampleRate = chosenRate
                        activeFormatLabel = lastAppliedMixerFormatLabel
                    }
                } else {
                    if (lastAppliedMixerDeviceId == devId &&
                        (lastAppliedBitPerfect || lastAppliedMixerActive)
                    ) {
                        am.clearPreferredMixerAttributes(attrs, dev)
                    }
                    resetMixerCache()
                }
            } catch (e: Exception) {
                resetMixerCache()
                bitPerfectMixerActive = false
                Log.d(logTag, "Failed to configure preferred mixer attributes", e)
            }
        } else {
            resetMixerCache()
        }

        val usbDev = inspectUsbDac()
        val btLabel = if (dev?.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            dev?.type == AudioDeviceInfo.TYPE_BLE_HEADSET
        ) {
            refreshBtCodecLabel()
        } else ""

        val reason = when {
            mode == "off" -> "Standard Mixing Pipeline"
            bitPerfectMixerActive -> "Android 14+ Bit-Perfect Mixer Active"
            shouldActivateBitPerfect && !mixerSupported ->
                "Direct Unity Path (DSP & Resampling Bypassed)"
            mode == "when_possible" && !rateSupportedByDev ->
                "Standby (${baseDesiredSr / 1000.0}kHz not natively exposed by DAC)"
            else -> "Standby"
        }

        val encList = encodingLabels(dev?.encodings)
        return mapOf(
            "device_name" to (dev?.productName?.toString() ?: usbDev?.productName ?: "System Output"),
            "device_type" to deviceTypeName(dev?.type ?: AudioDeviceInfo.TYPE_UNKNOWN),
            "sample_rates" to rates,
            "encodings" to encList,
            "mixer_supported" to mixerSupported,
            "mixer_active" to bitPerfectMixerActive,
            "bit_perfect_active" to bitPerfectActive,
            "bit_perfect_reason" to reason,
            "active_sample_rate" to activeSampleRate,
            "active_bit_depth" to activeFormatLabel,
            "usb_dac_connected" to (usbDev != null),
            "usb_dac_name" to (usbDev?.productName ?: ""),
            "usb_vid" to (usbDev?.vendorId ?: 0),
            "usb_pid" to (usbDev?.productId ?: 0),
            "bt_codec_label" to btLabel,
            "bt_permission_granted" to hasBtPermission(),
            "system_effects_bypass_active" to (bypassSystemEffects || bitPerfectEnabled)
        )
    }

    private fun deviceTypeName(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_USB_DEVICE,
        AudioDeviceInfo.TYPE_USB_HEADSET,
        AudioDeviceInfo.TYPE_USB_ACCESSORY -> "USB DAC"
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Wired Audio"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
        AudioDeviceInfo.TYPE_BLE_HEADSET -> "Bluetooth"
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Device Speaker"
        else -> "Audio Output"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, localChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(hasAudioPermission())
                    "requestPermission" -> requestAudioPermission(result)
                    "setHighRefreshRate" -> {
                        val on = call.argument<Boolean>("enabled") ?: true
                        setHighRefreshRate(on)
                        result.success(true)
                    }
                    "setKeepScreenOn" -> {
                        val on = call.argument<Boolean>("enabled") ?: false
                        setKeepScreenOn(on)
                        result.success(true)
                    }
                    "getLocalSongs" -> ioExecutor.execute {
                        try {
                            val songs = queryLocalSongs()
                            runOnUiThread { result.success(songs) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("SCAN_ERROR", e.message, null) }
                        }
                    }
                    "getSongArt" -> {
                        val uriStr = call.argument<String>("uri")
                        val fullRes = call.argument<Boolean>("fullRes") ?: false
                        if (uriStr == null) {
                            result.success(null)
                        } else {
                            ioExecutor.execute {
                                val bytes = extractEmbeddedArt(uriStr, fullRes)
                                runOnUiThread { result.success(bytes) }
                            }
                        }
                    }
                    "getAudioTechInfo" -> {
                        val uriStr = call.argument<String>("uri")
                        if (uriStr == null) {
                            result.success(null)
                        } else {
                            ioExecutor.execute {
                                val info = extractTechInfo(uriStr)
                                runOnUiThread { result.success(info) }
                            }
                        }
                    }
                    "getEmbeddedLyrics" -> {
                        val uriStr = call.argument<String>("uri")
                        val pathStr = call.argument<String>("path")
                        ioExecutor.execute {
                            val lyrics = readLocalLyrics(uriStr, pathStr)
                            runOnUiThread { result.success(lyrics) }
                        }
                    }
                    "getOfflineDir" -> {
                        val dir = File(filesDir, "offline_tracks")
                        if (!dir.exists()) dir.mkdirs()
                        result.success(dir.absolutePath)
                    }
                    "getNotifArtDir" -> {
                        val dir = File(cacheDir, "notif_art")
                        if (!dir.exists()) dir.mkdirs()
                        result.success(dir.absolutePath)
                    }
                    else -> result.notImplemented()
                }
            }

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, dspChannelName)
        dspChannel = channel
        registerAudioCallback()
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setBitPerfect" -> {
                        val exclusiveMode = call.argument<Boolean>("exclusiveMode") ?: false
                        val rawMode = call.argument<String>("mode")
                            ?: if (call.argument<Boolean>("enabled") == true) "when_possible" else "off"
                        val mode = if (exclusiveMode && rawMode == "off") "when_possible" else rawMode
                        val trackSr = call.argument<Int>("trackSampleRate")
                            ?: call.argument<Int>("sampleRate") ?: 44100
                        val srMode = call.argument<String>("sampleRateMode") ?: "variable"
                        val targetSr = call.argument<Int>("targetSampleRate") ?: 0
                        val bitDepth = call.argument<Int>("bitDepth") ?: 0
                        val upsample = call.argument<String>("upsampleMode") ?: "off"
                        val bypassSystemEffects = call.argument<Boolean>("bypassSystemEffects")
                            ?: call.argument<Boolean>("bypassSamsung") ?: false
                        val driverMode = call.argument<String>("driverMode") ?: "hires_direct"
                        result.success(
                            configureBitPerfect(
                                mode, trackSr, srMode, targetSr, bitDepth, upsample, bypassSystemEffects, driverMode
                            )
                        )
                    }
                    "getAudioOutputInfo" -> {
                        result.success(
                            configureBitPerfect(
                                bitPerfectMode,
                                lastTrackSampleRate,
                                lastSampleRateMode,
                                lastTargetSampleRate,
                                lastBitDepth,
                                lastUpsampleMode,
                                lastBypassSystemEffects,
                                lastDriverMode
                            )
                        )
                    }
                    "requestBtPermission" -> {
                        if (hasBtPermission()) {
                            initBluetoothA2dpObserver()
                            result.success(true)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            pendingBtPermResult?.success(false)
                            pendingBtPermResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.BLUETOOTH_CONNECT),
                                btPermRequestCode
                            )
                        } else {
                            result.success(true)
                        }
                    }
                    "attachSession" -> {
                        val sid = call.argument<Int>("sessionId") ?: 0
                        bindSession(sid)
                        result.success(boundSessionId > 0)
                    }
                    "applyDynamics" -> {
                        result.success(applyAmplifierDynamics(call))
                    }
                    "setBassBoost" -> {
                        if (bitPerfectEnabled) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val sid = call.argument<Int>("sessionId") ?: boundSessionId
                        bindSession(sid)
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val strength = (call.argument<Int>("strength") ?: 0).coerceIn(0, 1000)
                        try {
                            bassBoost?.let {
                                if (it.strengthSupported) it.setStrength(strength.toShort())
                                it.enabled = enabled && strength > 0
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "setVirtualizer" -> {
                        if (bitPerfectEnabled) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val sid = call.argument<Int>("sessionId") ?: boundSessionId
                        bindSession(sid)
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val strength = (call.argument<Int>("strength") ?: 0).coerceIn(0, 1000)
                        try {
                            virtualizer?.let {
                                if (it.strengthSupported) it.setStrength(strength.toShort())
                                it.enabled = enabled && strength > 0
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "setLoudness" -> {
                        if (bitPerfectEnabled) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val sid = call.argument<Int>("sessionId") ?: boundSessionId
                        bindSession(sid)
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val db = (call.argument<Double>("gainDb") ?: 0.0).coerceIn(0.0, 15.0)
                        try {
                            loudnessEnhancer?.let {
                                it.setTargetGain((db * 100.0).toInt())
                                it.enabled = enabled && db > 0.05
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "setReverb" -> {
                        // just_audio 0.10.5 exposes no attachAuxEffect/setAuxEffectSendLevel API.
                        result.success(false)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun readLocalLyrics(uriStr: String?, pathStr: String?): String? {
        if (!pathStr.isNullOrBlank()) {
            val dot = pathStr.lastIndexOf('.')
            val base = if (dot > 0) pathStr.substring(0, dot) else pathStr
            val lrcFile = File("$base.lrc")
            if (lrcFile.exists()) {
                try {
                    val txt = lrcFile.readText(Charsets.UTF_8).trim()
                    if (txt.isNotEmpty()) return txt
                } catch (e: Exception) {
                    Log.d(logTag, "Failed to read sidecar lyrics: $base.lrc", e)
                }
            }
        }

        val stream: InputStream? = try {
            if (!pathStr.isNullOrBlank() && File(pathStr).canRead()) {
                File(pathStr).inputStream()
            } else if (!uriStr.isNullOrBlank()) {
                contentResolver.openInputStream(Uri.parse(uriStr))
            } else null
        } catch (_: Exception) { null }

        stream ?: return null
        return stream.use { input ->
            try {
                val header = ByteArray(10)
                if (input.read(header) < 10) return@use null
                // ID3v2 tag
                if (header[0] == 'I'.code.toByte() && header[1] == 'D'.code.toByte() && header[2] == '3'.code.toByte()) {
                    val version = header[3].toInt() and 0xFF
                    val tagSize = ((header[6].toInt() and 0x7F) shl 21) or
                        ((header[7].toInt() and 0x7F) shl 14) or
                        ((header[8].toInt() and 0x7F) shl 7) or
                        (header[9].toInt() and 0x7F)
                    val buf = readUpTo(input, tagSize.coerceAtMost(2 * 1024 * 1024))
                    return@use parseId3Uslt(buf, version)
                }
                // FLAC tag blocks
                if (header[0] == 'f'.code.toByte() && header[1] == 'L'.code.toByte() && header[2] == 'a'.code.toByte() && header[3] == 'C'.code.toByte()) {
                    val rest = ByteArray(1024 * 1024)
                    val combined = ByteArrayOutputStream()
                    combined.write(header, 4, 6)
                    val n = input.read(rest)
                    if (n > 0) combined.write(rest, 0, n)
                    return@use parseFlacLyrics(combined.toByteArray())
                }
                null
            } catch (_: Exception) {
                null
            }
        }
    }

    private fun readUpTo(input: InputStream, maxBytes: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buf = ByteArray(16384)
        var remaining = maxBytes
        while (remaining > 0) {
            val r = input.read(buf, 0, minOf(buf.size, remaining))
            if (r <= 0) break
            out.write(buf, 0, r)
            remaining -= r
        }
        return out.toByteArray()
    }

    private fun parseId3Uslt(data: ByteArray, version: Int): String? {
        var pos = 0
        while (pos + 10 <= data.size) {
            val id = String(data, pos, 4, Charsets.ISO_8859_1)
            if (id[0] == '\u0000') break
            val size = if (version >= 4) {
                ((data[pos + 4].toInt() and 0x7F) shl 21) or
                    ((data[pos + 5].toInt() and 0x7F) shl 14) or
                    ((data[pos + 6].toInt() and 0x7F) shl 7) or
                    (data[pos + 7].toInt() and 0x7F)
            } else {
                ((data[pos + 4].toInt() and 0xFF) shl 24) or
                    ((data[pos + 5].toInt() and 0xFF) shl 16) or
                    ((data[pos + 6].toInt() and 0xFF) shl 8) or
                    (data[pos + 7].toInt() and 0xFF)
            }
            pos += 10
            if (size <= 0 || pos + size > data.size) break
            if (id == "USLT" && size > 4) {
                val enc = data[pos].toInt() and 0xFF
                val charset = when (enc) {
                    1 -> Charsets.UTF_16
                    2 -> Charsets.UTF_16BE
                    3 -> Charsets.UTF_8
                    else -> Charsets.ISO_8859_1
                }
                // Skip encoding(1) + lang(3) + descriptor up to null terminator
                var textStart = pos + 4
                if (enc == 1 || enc == 2) {
                    while (textStart + 1 < pos + size) {
                        if (data[textStart] == 0.toByte() && data[textStart + 1] == 0.toByte()) {
                            textStart += 2
                            break
                        }
                        textStart += 2
                    }
                } else {
                    while (textStart < pos + size && data[textStart] != 0.toByte()) textStart++
                    if (textStart < pos + size) textStart++
                }
                if (textStart < pos + size) {
                    val txt = String(data, textStart, pos + size - textStart, charset).trim('\u0000', ' ', '\r', '\n')
                    if (txt.isNotEmpty()) return txt
                }
            }
            pos += size
        }
        return null
    }

    private fun parseFlacLyrics(data: ByteArray): String? {
        var pos = 0
        while (pos + 4 <= data.size) {
            val headerByte = data[pos].toInt() and 0xFF
            val isLast = (headerByte and 0x80) != 0
            val blockType = headerByte and 0x7F
            val len = ((data[pos + 1].toInt() and 0xFF) shl 16) or
                ((data[pos + 2].toInt() and 0xFF) shl 8) or
                (data[pos + 3].toInt() and 0xFF)
            pos += 4
            if (pos + len > data.size) break
            if (blockType == 4 && len > 8) {
                // Vorbis comment block
                var p = pos
                val vendorLen = readLeInt(data, p); p += 4 + vendorLen
                if (p + 4 <= pos + len) {
                    val count = readLeInt(data, p); p += 4
                    for (i in 0 until count) {
                        if (p + 4 > pos + len) break
                        val clen = readLeInt(data, p); p += 4
                        if (clen < 0 || p + clen > pos + len) break
                        val entry = String(data, p, clen, Charsets.UTF_8)
                        p += clen
                        val eq = entry.indexOf('=')
                        if (eq > 0) {
                            val key = entry.substring(0, eq).uppercase()
                            if (key == "LYRICS" || key == "UNSYNCEDLYRICS" || key == "SYNCEDLYRICS") {
                                val v = entry.substring(eq + 1).trim()
                                if (v.isNotEmpty()) return v
                            }
                        }
                    }
                }
            }
            pos += len
            if (isLast) break
        }
        return null
    }

    private fun readLeInt(b: ByteArray, o: Int): Int =
        (b[o].toInt() and 0xFF) or
            ((b[o + 1].toInt() and 0xFF) shl 8) or
            ((b[o + 2].toInt() and 0xFF) shl 16) or
            ((b[o + 3].toInt() and 0xFF) shl 24)

    private fun requiredPermission(): String {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
    }

    private fun hasAudioPermission(): Boolean {
        return ContextCompat.checkSelfPermission(this, requiredPermission()) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun requestAudioPermission(result: MethodChannel.Result) {
        if (hasAudioPermission()) {
            result.success(true)
            return
        }
        pendingPermResult?.success(false)
        pendingPermResult = result
        ActivityCompat.requestPermissions(this, arrayOf(requiredPermission()), permRequestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permRequestCode) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermResult?.success(granted)
            pendingPermResult = null
        } else if (requestCode == btPermRequestCode) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            if (granted) initBluetoothA2dpObserver()
            pendingBtPermResult?.success(granted)
            pendingBtPermResult = null
        }
    }

    private fun queryLocalSongs(): List<Map<String, Any?>> {
        if (!hasAudioPermission()) return emptyList()
        val list = mutableListOf<Map<String, Any?>>()
        val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val projectionList = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.MIME_TYPE,
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.TRACK
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            projectionList.add(MediaStore.Audio.Media.BITRATE)
        }
        val selection = "${MediaStore.Audio.Media.IS_MUSIC} != 0 OR ${MediaStore.Audio.Media.MIME_TYPE} LIKE 'audio/%'"
        val sortOrder = "${MediaStore.Audio.Media.TITLE} ASC"

        contentResolver.query(collection, projectionList.toTypedArray(), selection, null, sortOrder)?.use { cursor ->
            val idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
            val titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val durationCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
            val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
            val mimeCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE)
            val dataCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
            val trackCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TRACK)
            val bitrateCol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                cursor.getColumnIndex(MediaStore.Audio.Media.BITRATE)
            } else -1

            while (cursor.moveToNext()) {
                val id = cursor.getLong(idCol)
                val durationMs = cursor.getLong(durationCol)
                val size = cursor.getLong(sizeCol)
                if (durationMs < 3000 || size < 10240) continue

                val path = cursor.getString(dataCol) ?: ""
                val title = cursor.getString(titleCol)?.takeIf { it.isNotBlank() }
                    ?: File(path).nameWithoutExtension
                val rawArtist = cursor.getString(artistCol)
                val artist = if (rawArtist.isNullOrBlank() || rawArtist == "<unknown>") {
                    "Unknown Artist"
                } else rawArtist
                val rawAlbum = cursor.getString(albumCol)
                val folder = File(path).parentFile?.name ?: "Device Storage"
                val album = if (rawAlbum.isNullOrBlank() || rawAlbum == "<unknown>") folder else rawAlbum
                val contentUri = ContentUris.withAppendedId(collection, id).toString()
                val mime = cursor.getString(mimeCol) ?: "audio/mpeg"
                val ext = File(path).extension.uppercase().ifEmpty {
                    mime.substringAfter('/').uppercase()
                }
                val trackRaw = cursor.getInt(trackCol)
                val trackNum = if (trackRaw > 0) trackRaw % 1000 else null
                var kbps = if (bitrateCol >= 0) (cursor.getInt(bitrateCol) / 1000) else 0
                if (kbps <= 0 && durationMs > 0) {
                    kbps = ((size * 8L) / durationMs).toInt()
                }

                list.add(
                    mapOf(
                        "id" to id,
                        "uri" to contentUri,
                        "path" to path,
                        "title" to title,
                        "artist" to artist,
                        "album" to album,
                        "folder" to folder,
                        "duration" to (durationMs / 1000).toInt(),
                        "size" to size,
                        "bitrate" to kbps,
                        "format" to ext,
                        "track_number" to trackNum
                    )
                )
            }
        }
        return list
    }

    private fun compressDownscaledBitmap(src: Bitmap, maxDim: Int, quality: Int): ByteArray? {
        return try {
            val w = src.width
            val h = src.height
            val scale = if (maxOf(w, h) > maxDim) maxDim.toFloat() / maxOf(w, h).toFloat() else 1f
            val target = if (scale < 0.99f) {
                Bitmap.createScaledBitmap(
                    src,
                    maxOf(1, (w * scale).toInt()),
                    maxOf(1, (h * scale).toInt()),
                    true
                )
            } else src
            val out = ByteArrayOutputStream()
            target.compress(Bitmap.CompressFormat.JPEG, quality, out)
            if (target !== src) target.recycle()
            src.recycle()
            out.toByteArray()
        } catch (e: Exception) {
            try { src.recycle() } catch (recycleErr: Exception) { Log.d(logTag, "Bitmap recycle failed", recycleErr) }
            Log.d(logTag, "Failed to compress artwork bitmap", e)
            null
        }
    }

    private fun downscaleBytes(raw: ByteArray, maxDim: Int, quality: Int): ByteArray? {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
            val w = bounds.outWidth
            val h = bounds.outHeight
            if (w <= 0 || h <= 0) return null
            var sample = 1
            while (maxOf(w / sample, h / sample) >= maxDim * 2) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.RGB_565
            }
            val decoded = BitmapFactory.decodeByteArray(raw, 0, raw.size, opts)
                ?: BitmapFactory.decodeByteArray(
                    raw,
                    0,
                    raw.size,
                    BitmapFactory.Options().apply { inSampleSize = sample }
                )
                ?: return null
            compressDownscaledBitmap(decoded, maxDim, quality)
        } catch (_: Exception) {
            null
        }
    }

    private fun loadAlbumArtById(uri: Uri, maxDim: Int, quality: Int): ByteArray? {
        return try {
            var albumId: Long = -1L
            contentResolver.query(
                uri,
                arrayOf(MediaStore.Audio.Media.ALBUM_ID),
                null,
                null,
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val col = cursor.getColumnIndex(MediaStore.Audio.Media.ALBUM_ID)
                    if (col >= 0) albumId = cursor.getLong(col)
                }
            }
            if (albumId <= 0L) return null
            val artUri = ContentUris.withAppendedId(
                Uri.parse("content://media/external/audio/albumart"),
                albumId
            )
            val raw = contentResolver.openInputStream(artUri)?.use { it.readBytes() } ?: return null
            if (raw.isEmpty()) return null
            downscaleBytes(raw, maxDim, quality)
        } catch (_: Exception) {
            null
        }
    }

    private fun extractEmbeddedArt(uriStr: String, fullRes: Boolean = false): ByteArray? {
        val maxDim = if (fullRes) 512 else 256
        val quality = if (fullRes) 86 else 80
        val uri = try { Uri.parse(uriStr) } catch (_: Exception) { return null }

        // 1. Fast OS-cached thumbnail lookup on Android 10+
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && uri.scheme == "content") {
            try {
                val bmp = contentResolver.loadThumbnail(uri, Size(maxDim, maxDim), null)
                val compressed = compressDownscaledBitmap(bmp, maxDim, quality)
                if (compressed != null && compressed.isNotEmpty()) return compressed
            } catch (e: Exception) {
                Log.d(logTag, "loadThumbnail unavailable for $uriStr: ${e.message}")
            }
        }

        // 2. Embedded picture via MediaMetadataRetriever (direct path, context URI, or FD)
        val retriever = MediaMetadataRetriever()
        try {
            var loaded = false
            if (uri.scheme == "file" || uri.scheme == null) {
                try {
                    retriever.setDataSource(uri.path ?: uriStr)
                    loaded = true
                } catch (e: Exception) {
                    Log.d(logTag, "setDataSource(path) failed for art: $uriStr: ${e.message}")
                }
            } else {
                try {
                    retriever.setDataSource(this, uri)
                    loaded = true
                } catch (e: Exception) {
                    Log.d(logTag, "setDataSource(uri) failed for art: $uriStr: ${e.message}")
                }
                if (!loaded) {
                    try {
                        contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
                            retriever.setDataSource(pfd.fileDescriptor)
                            loaded = true
                        }
                    } catch (e: Exception) {
                        Log.d(logTag, "setDataSource(fd) failed for art: $uriStr: ${e.message}")
                    }
                }
            }
            if (loaded) {
                val raw = retriever.embeddedPicture
                if (raw != null && raw.isNotEmpty()) {
                    val out = downscaleBytes(raw, maxDim, quality)
                    if (out != null && out.isNotEmpty()) return out
                }
            }
        } catch (e: Exception) {
            Log.d(logTag, "Embedded art extraction failed for $uriStr: ${e.message}")
        } finally {
            try { retriever.release() } catch (e: Exception) { Log.d(logTag, "retriever.release failed: ${e.message}") }
        }

        // 3. Legacy MediaStore albumart URI fallback
        if (uri.scheme == "content") {
            return loadAlbumArtById(uri, maxDim, quality)
        }
        return null
    }

    private fun extractTechInfo(uriStr: String): Map<String, Any?> {
        var sampleRate = 44100
        var bitrateKbps = 0
        var channels = 2
        val extractor = MediaExtractor()
        try {
            val uri = Uri.parse(uriStr)
            if (uri.scheme == "file" || uri.scheme == null) {
                extractor.setDataSource(uri.path ?: uriStr)
            } else {
                extractor.setDataSource(this, uri, null)
            }
            if (extractor.trackCount > 0) {
                val fmt = extractor.getTrackFormat(0)
                if (fmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                    sampleRate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                }
                if (fmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                    channels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                }
                if (fmt.containsKey(MediaFormat.KEY_BIT_RATE)) {
                    bitrateKbps = fmt.getInteger(MediaFormat.KEY_BIT_RATE) / 1000
                }
            }
        } catch (e: Exception) {
            Log.d(logTag, "MediaExtractor tech info failed for $uriStr", e)
        } finally {
            try { extractor.release() } catch (e: Exception) { Log.d(logTag, "extractor.release failed", e) }
        }

        if (bitrateKbps <= 0) {
            val retriever = MediaMetadataRetriever()
            try {
                val uri = Uri.parse(uriStr)
                if (uri.scheme == "file" || uri.scheme == null) {
                    retriever.setDataSource(uri.path ?: uriStr)
                } else {
                    retriever.setDataSource(this, uri)
                }
                val br = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull()
                if (br != null && br > 0) bitrateKbps = br / 1000
            } catch (e: Exception) {
                Log.d(logTag, "MediaMetadataRetriever bitrate lookup failed for $uriStr", e)
            } finally {
                try { retriever.release() } catch (e: Exception) { Log.d(logTag, "retriever.release failed", e) }
            }
        }

        return mapOf(
            "sample_rate" to sampleRate,
            "bitrate" to bitrateKbps,
            "channels" to channels
        )
    }
}
