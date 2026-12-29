# QUANT Microphone (experimental, macOS 15+)

This optional Core Audio plug-in provides one duplex device named **QUANT Microphone**.
QUANT sends audio to its output by UID `org.quant-community.mac.virtual-mic`.
Select the matching input in a recording or call app. Both streams use interleaved
stereo Float32 PCM at 48 kHz. Neither stream is eligible as a system default.

**Shared audio.** Any app that writes to this output can contribute to the mix.
Any permitted recorder selecting this input can receive the mix. Keep a physical
microphone selected as QUANT's source to avoid feedback. Apps that only open
the system default microphone cannot use this device.

## Build and test

With Xcode selected, run from the repository root in a fresh output directory.

```sh
out="$(mktemp -d)"
QUANT_ARCH=universal macos/VirtualMic/build.sh "$out"
```

Omit `QUANT_ARCH` for the host architecture, or select `arm64` or `x86_64`.
The build signs locally with an ad hoc signature unless `QUANT_MIC_SIGN_IDENTITY`
names a local signing identity. It verifies the bundle and runs a synthetic
in-process test on a matching host architecture. The test loads the actual
CFPlugIn factory with a simulated host. It opens no live devices. A successful
test leaves `$out/QUANTMicrophone.driver` for manual evaluation. Cross-builds
without a native slice skip execution.

## Optional system installation and removal

Installation is separate from the app. It requires administrator access and
affects all users. Only install a build you trust. Local signing provides no
notarization. macOS or organizational policy may reject the driver. Leave
system protections enabled.

1. Quit audio apps. In Finder, use **Go → Go to Folder** to open
   `/Library/Audio/Plug-Ins/HAL/`. Copy the complete `QUANTMicrophone.driver`
   bundle there, authenticate as requested and restart the Mac.
2. Check both streams in Audio MIDI Setup. Start sending from QUANT and select
   **QUANT Microphone** as input in the receiving app. Verify that stopping
   the sender leaves silence when no other app is writing to the device.
3. To remove it, quit audio apps, move only `QUANTMicrophone.driver` out of that
   HAL folder, authenticate and restart. Removing QUANT alone leaves the driver installed.

The plug-in matches input and output by frame on a shared Mach clock. Its
16,384-frame ring bounds storage, with no extra fixed playback delay.
Unwritten, overwritten and invalidated frames return silence. A client stopping
or disconnecting invalidates queued audio for all clients and can cause a short gap.
The hostless test cannot establish system loading, app compatibility or live latency.
See [Apple’s driver guide](https://developer.apple.com/documentation/coreaudio/creating-an-audio-server-driver-plug-in).
