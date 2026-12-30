# Prestazioni per funzione

Generato da `scripts/perf.py --update`. Build Release nel simulatore: cicli e tempi sono del Mac, non dell'iPhone.

**Misure su iPhone:** ancora da fare (Impostazioni → Sperimentale → Misura le prestazioni).

| Funzione | Tempo | Cicli | Istruzioni |
|---|--:|--:|--:|
| PhotoProcessor.process/LUT_12MP | 21.47 ms | 76,691,545 | 361,920,024 |
| LUTParser.parse/33 | 20.53 ms | 93,727,267 | 645,479,601 |
| VideoBurner.burn/4k | 3.75 ms | 1,751,701 | 2,570,252 |
| VideoBurner.init | 1.28 ms | 1,744,646 | 4,018,555 |
| ProfileSlot.save | 120.7 µs | 284,399 | 1,005,770 |
| FrameAnalyzer.analyze/istogramma_4k | 86.8 µs | 126,238 | 382,658 |
| FrameAnalyzer.analyze/istogramma+zebra_4k | 71.0 µs | 126,273 | 464,115 |
| Geotag.exif | 69.5 µs | 320,557 | 1,314,151 |
| LUTLibrary.buildTree | 40.9 µs | 188,892 | 846,335 |
| LUT3D.makeFilter | 28.9 µs | 128,739 | 356,947 |
| LUTLibrary.url | 21.6 µs | 99,635 | 512,849 |
| RecordingReport.summary | 16.1 µs | 74,836 | 301,452 |
| LUTLibrary.relativePath | 12.8 µs | 58,823 | 299,136 |
| SpectrumAnalyzer.add | 12.5 µs | 57,506 | 246,399 |
| AudioConformer.conform/ricampiona | 10.6 µs | 49,123 | 240,189 |
| AudioSamples.keeping/un_canale | 10.4 µs | 133,042 | 622,875 |
| AudioSamples.levels | 10.2 µs | 44,723 | 360,662 |
| PerfLog.cpuUsage | 7.8 µs | 35,865 | 165,896 |
| AudioContinuity.pieces/buco | 7.7 µs | 35,355 | 149,739 |
| SpectrumAnalyzer.bands | 4.3 µs | 19,795 | 139,542 |
| RecordingPipeline.appendAudio/a_riposo | 4.1 µs | 18,959 | 119,249 |
| ProfileSlot.load | 3.5 µs | 16,658 | 93,288 |
| Geotag.movieMetadata | 3.5 µs | 17,927 | 89,207 |
| AudioSamples.pcm | 3.2 µs | 23,016 | 107,029 |
| AudioSamples.normalized | 3.1 µs | 13,791 | 94,198 |
| ExposureMath.nearest | 2.6 µs | 11,643 | 83,248 |
| ExposureMath.stops | 2.4 µs | 10,904 | 68,066 |
| ViewSettings.reset | 1.8 µs | 8,885 | 51,887 |
| AudioSamples.sample | 1.3 µs | 5,518 | 27,087 |
| ScopeShape.path | 1.3 µs | 5,815 | 37,007 |
| ScopeShape.area | 1.3 µs | 5,773 | 38,073 |
| Geotag.iso6709 | 959 ns | 4,424 | 24,851 |
| LUTLibrary.title | 596 ns | 2,754 | 16,882 |
| ExposureMath.halfFrameShutter | 415 ns | 1,910 | 4,837 |
| AudioQuality.writerSettings | 262 ns | 1,196 | 6,994 |
| AudioSamples.selected | 158 ns | 731 | 4,613 |
| RecordingPipeline.appendVideo/a_riposo | 124 ns | 573 | 3,591 |
| PauseTimeline.adjusted/10_pause | 120 ns | 555 | 4,146 |
| AudioInputPreference.choose | 113 ns | 527 | 3,544 |
| SpectrumTrace.update | 100 ns | 459 | 3,347 |
| CameraProfile.matches | 94 ns | 432 | 2,058 |
| ZoomMath.zoomStops | 86 ns | 399 | 2,608 |
| ZoomMath.lensStarts | 65 ns | 306 | 2,038 |
| RecordingSpace.estimatedBitsPerSecond | 58 ns | 268 | 1,581 |
| AudioContinuity.pieces/continuo | 52 ns | 237 | 1,578 |
| AudioSamples.format | 51 ns | 232 | 1,578 |
| ChannelLevel.loudest | 34 ns | 156 | 1,104 |
| Geotag.isUsable | 32 ns | 145 | 1,052 |
| PerfLog.tick | 29 ns | 133 | 902 |
| AudioContinuity.end | 25 ns | 117 | 784 |
| VideoCodec.resolved | 23 ns | 108 | 688 |
| HistogramScope.clips | 22 ns | 103 | 642 |
| ExposureMath.shutterLabel | 21 ns | 98 | 737 |
| ExposureMath.fit | 19 ns | 89 | 522 |
| PhotoProcessor.process/nulla_da_fare | 18 ns | 75 | 454 |
| ZoomMath.zoom | 17 ns | 75 | 500 |
| ZoomMath.lensIndex | 15 ns | 70 | 420 |
| ExposureMath.autoISO | 14 ns | 67 | 391 |
| VideoColorSpace.resolved | 14 ns | 68 | 467 |
| ExposureMath.shotISO | 14 ns | 63 | 362 |
| VideoBurner.canBurn | 14 ns | 53 | 319 |
| WriterStartGate.videoArrived | 14 ns | 64 | 365 |
| ExposureMath.stopsBetween | 13 ns | 58 | 324 |
| ExposureMath.snap | 13 ns | 58 | 319 |
| ZoomMath.deviceZoom | 13 ns | 58 | 319 |
| ZoomMath.displayZoom | 13 ns | 58 | 319 |
| RecordingSpace.minutes | 12 ns | 57 | 360 |
| SpectrumAnalyzer.position | 12 ns | 57 | 320 |
| ZoomMath.ringPosition | 12 ns | 54 | 319 |
| FormatGuide.rect | 11 ns | 52 | 381 |
| LevelController.deviation | 10 ns | 47 | 319 |
| FocusMode.deviceModeToApply | 10 ns | 47 | 346 |
| AudioSamples.decibels | 10 ns | 44 | 320 |

## Non misurate (227 di 293 nomi di funzione)

Pilotano la fotocamera, disegnano l'interfaccia, o sono private.

AudioContinuity.block, AudioMeter.update, AudioMeter.updateSpectrum, AudioMeterView.bar, AudioSamples.discreteLayout, AudioSamples.interleavedFormat, CameraController.apply180DegreeShutter, CameraController.applyCaptureExposure, CameraController.applyDataOutputRotation, CameraController.applyExposure, CameraController.applyManualSettings, CameraController.applyPreviewRotation, CameraController.applyProfile, CameraController.applyStabilization, CameraController.attachPreviewLayer, CameraController.autoShotISO, CameraController.beginRecordingBackgroundTask, CameraController.checkRemainingSpace, CameraController.clamped, CameraController.clampedDuration, CameraController.clearAudioMeter, CameraController.configureExposure, CameraController.configureFocusAndWhiteBalance, CameraController.configureLivePhoto, CameraController.configureManualAudioSession, CameraController.configureMicrophone, CameraController.currentProfile, CameraController.describeAudioRoute, CameraController.deviceForZoom, CameraController.endLongExposure, CameraController.endRecordingBackgroundTask, CameraController.fileOutput, CameraController.finalizeCaptureIfReady, CameraController.keepUnsaved, CameraController.leaveManualAudioSession, CameraController.loadLine, CameraController.measureGrayWorldWhiteBalance, CameraController.meterChanged, CameraController.movieDidFinish, CameraController.observeAudioLevels, CameraController.observeRecorder, CameraController.observeSessionInterruptions, CameraController.photoOutput, CameraController.physicalLens, CameraController.publishAudioInputInfo, CameraController.publishCaptureRotation, CameraController.publishExposureRange, CameraController.publishManualState, CameraController.reapplyForLUT, CameraController.restartSession, CameraController.resumeAudio, CameraController.rotate, CameraController.runPerformanceMeasure, CameraController.saveProfile, CameraController.saveUnsavedRecordings, CameraController.sessionQueueIdle, CameraController.sessionWasInterrupted, CameraController.setAudioInputPreference, CameraController.setAudioMonitor, CameraController.setAudioStereo, CameraController.setAutoFocus, CameraController.setBurnLUTInVideo, CameraController.setCustomExposure, CameraController.setExposureProgram, CameraController.setLensLocked, CameraController.setManualFocus, CameraController.setOutputs, CameraController.setSpectrumEnabled, CameraController.setVideoStabilization, CameraController.setWhiteBalance, CameraController.setWhiteBalanceTint, CameraController.setWindReduction, CameraController.settle, CameraController.startNewRecorder, CameraController.togglePauseRecording, CameraController.trackRotation, CameraController.turnTorchOff, CameraController.updateAudioInput, CameraController.updateRecordingOutputs, CameraController.updateRemainingMinutes, CameraController.zoneDeviceRect, CameraPreviewView.makeCoordinator, CameraPreviewView.makeUIView, CameraPreviewView.updateUIView, CameraProfile.comparable, CaptureEventCatcher.makeUIView, CaptureEventCatcher.updateUIView, ContentView.commitZonePosition, ContentView.markDialActive, ContentView.modeButton, ContentView.showFocusReticle, ContentView.triggerHalfPressFocus, Coordinator.handleTap, DiagnosticsReporter.didReceive, DiagnosticsReporter.start, DialZoomController.attach, DialZoomController.handleMove, DialZoomController.handleOversizedDelta, DialZoomController.start, EventLog.add, FrameAnalyzer.captureOutput, GestureDeferringViewController.refreshDeferral, GestureDeferringViewController.viewDidLoad, LUTLibrary.importLUT, LUTLibrary.scan, LUTMetalView.draw, LUTMetalView.mtkView, LUTPreviewRenderer.captureOutput, LUTPreviewRenderer.consumeLatestImage, LUTPreviewRenderer.setLUT, LUTPreviewRenderer.setMirrored, LUTPreviewView.makeUIView, LUTPreviewView.updateUIView, LevelController.start, LevelController.stop, LocationTagger.locationManager, LocationTagger.locationManagerDidChangeAuthorization, LocationTagger.setEnabled, LocationTagger.start, LocationTagger.store, ManualControlsButtons.panelButton, ManualControlsPanel.chip, ManualControlsPanel.hint, ManualControlsPanel.stopSlider, PauseTimeline.pause, PauseTimeline.resume, PendingCapture.addOutput, PendingCapture.adjustZoom, PendingCapture.animateZoom, PendingCapture.applyHDRPreference, PendingCapture.applyVideoFormat, PendingCapture.applyZoom, PendingCapture.capturePhoto, PendingCapture.changeZoom, PendingCapture.computeAvailableFrameRates, PendingCapture.computeAvailableResolutions, PendingCapture.configureSession, PendingCapture.cycleFlashMode, PendingCapture.focus, PendingCapture.importLUT, PendingCapture.install, PendingCapture.loadPersistedSettings, PendingCapture.makePhotoSettings, PendingCapture.performCapture, PendingCapture.preferredDevice, PendingCapture.processPhoto, PendingCapture.reapplySession, PendingCapture.reapplyVideoFormat, PendingCapture.refreshAvailableLUTs, PendingCapture.refreshZoomRange, PendingCapture.reportMissingCamera, PendingCapture.reportPermissionDenied, PendingCapture.requestAccessAndConfigure, PendingCapture.restoreZoom, PendingCapture.setActiveLUT, PendingCapture.setFocusMode, PendingCapture.setHDREnabled, PendingCapture.setHistogramEnabled, PendingCapture.setMode, PendingCapture.setPhotoColorSpace, PendingCapture.setPhotoFormat, PendingCapture.setRecordingPaused, PendingCapture.setVideoCodec, PendingCapture.setVideoColorSpace, PendingCapture.setVideoFrameRate, PendingCapture.setVideoResolution, PendingCapture.setZebraEnabled, PendingCapture.setZoom, PendingCapture.startRecordingTimer, PendingCapture.startVideoRecording, PendingCapture.stopRecordingTimer, PendingCapture.stopVideoRecording, PendingCapture.toggleCameraPosition, PendingCapture.triggerShutter, PerfLog.frameCount, PerfLog.measure, PerfLog.median, PerfLog.now, PerfLog.takeFrames, PerfLog.takeSteps, ProfileSlot.key, QualitySettingsSheet.label, QuickMenuPanel.next, QuickMenuPanel.onOff, QuickMenuPanel.profileChip, QuickMenuPanel.requestSave, QuickMenuPanel.save, QuickMenuPanel.show, QuickMenuPanel.tile, RecordingPipeline.captureOutput, RingControlView.set, ScopeBackground.body, ShutterInputController.attach, ShutterInputController.handle, ShutterInputController.start, Side.draw, Side.line, Side.markIndex, Side.point, Side.set, SideRingsView.focusRing, SideRingsView.zoomRing, State.appendAudio, State.appendVideo, State.conformed, State.deliver, State.finish, State.now, State.pause, State.publishLevels, State.resume, State.retimed, State.setSpectrumEnabled, State.start, State.stop, State.write, SystemGestureDeferrer.makeUIViewController, SystemGestureDeferrer.updateUIViewController, VideoBurner.buffer, View.hiddenWhileRecording, View.topBarTarget, WriterError.appendAudio, WriterError.appendVideo, WriterError.finish, WriterStartGate.audioArrived, ZoomControlView.isActive, ZoomControlView.label
