# Third-party sources and notices

## 1. BlackHole (`kkMic.driver`)

The bundled `kkMic` virtual audio HAL driver (`kkMic.app/Contents/Resources/kkMic.driver`) is built directly from upstream [ExistentialAudio/BlackHole](https://github.com/ExistentialAudio/BlackHole) source code:

- **Upstream repository**: <https://github.com/ExistentialAudio/BlackHole>
- **Pinned upstream version / tag**: `v0.6.1`
- **License**: GNU General Public License v3.0 (`GPL-3.0`), included at `Driver/LICENSES/BlackHole-GPL-3.0.txt`, `kkMic.app/Contents/Resources/BlackHole-GPL-3.0.txt`, and `kkMic.app/Contents/Resources/kkMic.driver/Contents/Resources/LICENSE`.
- **Build-time customization defines (`GCC_PREPROCESSOR_DEFINITIONS`)**:
  - `DEBUG=0`
  - `kNumber_Of_Channels=2`
  - `kSampleRates=48000`
  - `kPlugIn_BundleID="local.kkmic.driver"`
  - `kDriver_Name="kkMic"` (produces device UID `kkMic2ch_UID` and model UID `kkMic2ch_ModelUID`)
  - `kDevice_Name="kkMic"`
  - `kDevice2_Name="kkMic 2"`
- **Info.plist & source customizations**:
  - `CFBundleIdentifier = local.kkmic.driver`
  - `CFBundleName = kkMic`
  - `CFPlugInFactories` / `CFPlugInTypes` factory UUID = `424A1E04-7A94-4D48-A4BF-F4D4243B23F0` (`BlackHole_Create`)
  - `kkMicBuildSource = ExistentialAudio/BlackHole@v0.6.1`
  - `BlackHole/BlackHole.c`: `kAudioDeviceTransportTypeVirtual` replaced with `kAudioDeviceTransportTypeUSB` so `AVCaptureDevice`-based speech applications (such as Doubao Input Method) discover `kkMic` as a selectable audio input.
- **Corresponding source**: The complete corresponding source code for `kkMic.driver` consists of the unmodified upstream `ExistentialAudio/BlackHole` source tree at tag `v0.6.1` together with our build script `Driver/build-blackhole-driver.sh` in this repository.

---

## 2. Native helper (`kkMicRemoteHelper`)

kkMic includes a native helper (`kkMic Remote Helper`) copied from the user's existing Chromecast Voice Remote Vokie plugin working copy and subsequently modified. Its snapshot provenance and original Git commit are recorded in `Native/Helper/SOURCE.md`. The plugin credits [vRemoter](https://github.com/VincentKingHsu/vRemoter) for public Chromecast Voice Remote and ATVV protocol research, as well as [fanxeon/mi-ao](https://github.com/fanxeon/mi-ao) and [b0o/ATVVoice](https://github.com/b0o/ATVVoice). No affiliation is implied.
