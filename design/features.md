# Matrice delle funzioni

Cosa fa l'app, quale test automatico lo controlla e se è stato provato sull'iPhone. `scripts/coverage.py` controlla che i test citati esistano e conta le funzioni scoperte.

Regole: una funzione nuova entra qui nello stesso commit che la introduce; un bug corretto aggiunge il suo test. Nella colonna "Telefono": `✓ 1.1` = provata nella build 11, `✓ 2.0` = provata nella build 12 o successive, `da provare` altrimenti.

| Funzione | Test automatici | Telefono |
|---|---|---|
| Scatto foto JPEG/HEIF/RAW | | ✓ 1.1 |
| Spazio colore foto | `testPhotoConversionEmbedsProfileAndKeepsMetadata` `testNothingToDoReturnsOriginalData` | ✓ 1.1 |
| Live Photo | | ✓ 1.1 |
| Flash, timer, HDR | | ✓ 1.1 |
| Zoom e cambio obiettivo | `testZoomStopsFullRangeWithUltraWide` `testLensSelectionOnDualWide` `testLensSelectionOnTriple` | ✓ 1.1 |
| Zoom: comandi a schermo | `testLabelFormatting` `testIsActiveToleratesSmallDrift` | ✓ 1.1 |
| Fuoco AF-C, AF-S, MF | `testContinuousFocusStaysContinuousAfterTap` `testSingleFocusMovesOnlyOnTap` `testManualFocusIgnoresTap` | ✓ 1.1 |
| Area fuoco e misurazione a zona | `testFitGrowsToMinimumKeepingCenter` `testFitStaysInsideFrameAtTheEdges` | ✓ 1.1 |
| Esposizione P, S, M e compensazione | `testShotISOKeepsPreviewBrightness` `testAutoISOLowersWhenTooBright` `testSnapUsesThirdsAndClamps` | ✓ 1.1 |
| Bilanciamento del bianco | | ✓ 1.1 |
| LUT: importazione e libreria | `testValidCubeWithCommentsAndTitleIsParsed` `test1DLUTIsRejected` `testLUTPathIsRelativeToTheLibrary` | ✓ 1.1 |
| LUT: anteprima e foto | `testSavedPhotoAppliesLUTOnGammaEncodedValues` | ✓ 1.1 |
| Profili C1-C3 e avvio pulito | `testSavedProfileRoundTripsAndStaysInItsSlot` `testViewSettingsAreOffAfterReset` `testZoomAndUnusedValuesDoNotMarkAProfileAsModified` `testPhotoAndVideoHaveSeparateSlots` `testSettingsOfTheOtherModeDoNotMarkAProfileAsModified` `testFlashBelongsToPhotoAndTorchToVideo` | ✓ 1.1 |
| Posizione GPS in foto e video | `testExifUsesHemisphereReferences` `testISO6709PadsDegrees` `testStaleOrInvalidFixIsIgnored` | ✓ 1.1 |
| Livella | `testLevelIsMeasuredFromNearestUprightOrientation` | ✓ 1.1 |
| Istogramma, zebra, griglia | | ✓ 1.1 |
| Accessorio esterno | `testLargerAxisWins` `testHalfPressBurstDebouncedToOneFire` | ✓ 1.1 |
| Video: risoluzione, fps, codec, colore | `testVideoColorSpaceFallsBackWhenUnsupported` `testCodecNeverRecordsTenBitAsH264` | ✓ 1.1 |
| Video: registrazione di sistema e QuickTake | | ✓ 1.1 |
| Microfono e musica di altre app | | ✓ 1.1 |
| Interruzioni (chiamate, background) | | ✓ 1.1 |
| Nuovo registratore: video e audio | `testPipelineWritesVideoAndAudio` `testGateWaitsForAudioThenGivesUp` `testStopBeforeAnyFrameReportsAnError` `testFramesCapturedBeforeStartAreSkipped` | ✓ 2.0 |
| Nuovo registratore: 4K, HDR, calore, sincronia | | da provare |
| Nuovo registratore: ripresa salvata in background o dopo un errore | | da provare |
| Pausa e ripresa | `testPauseTimelineRemovesThePausedSpan` `testPipelinePauseAndLateFrames` | da provare |
| Continuità dell'audio | `testAudioContinuityFillsGapsAndTrimsOverlaps` `testAudioGapsDoNotShortenTheTrack` | da provare |
| Stabilizzazione | | ✓ 2.0 |
| Spazio libero | `testRemainingMinutes` | da provare |
| Otturatore a 180° | `testHalfFrameShutter` | da provare |
| Livelli audio e monitor | `testLevelsPerChannel` `testPeakIsHeldThenReleased` | ✓ 2.0 |
| Scelta dei canali | `testChannelSelectionNeverLeavesNone` `testKeepingDropsTheDisabledChannel` `testPipelineRecordsOnlySelectedChannelsInEachQuality` | da provare |
| Qualità audio (AAC, PCM) | `testMoreThanTwoChannelsAreWrittenAsPCM` `testPipelineRecordsOnlySelectedChannelsInEachQuality` | da provare |
| Stereo e riduzione del vento | | da provare |
| LUT impressa nel video | `testBurnerAppliesLUTToFrames` `testPipelineRecordsProcessedFrames` | da provare |
| Spettro audio | `testSpectrumPeaksAtTheToneFrequency` `testSpectrumNeedsAFullWindow` | ✓ 2.0 |
| Guide di formato | `testFormatGuideIsCenteredInTheRecordedFrame` | da provare |
| Blocco obiettivo in ripresa | | ✓ 2.0 |
| Istogramma e spettro ai lati | `testValuesRunBottomToTopAndGrowFromTheirEdge` `testClippingIsReportedAtEitherEnd` `testHistogramScopeDraws` `testSpectrumScopeDrawsOnlyWithATrace` `testTraceRisesAtOnceAndFallsSlowly` | da provare |
| Salto allo zoom toccando la ghiera | `testTappingARingLabelPicksThatStop` | da provare |
| Schermata essenziale in ripresa e pannelli in orizzontale | | da provare |
| Scelta del microfono in ingresso | `testPreferredInputPicksPhoneOrExternal` `testAudioRouteDescriptionSaysChannelsAndOrientation` | ✓ 2.0 |
| Cambio di microfono durante la ripresa | `testPipelineSurvivesAChangeOfAudioInput` `testConformerKeepsTheDurationAcrossBlocks` | da provare |
| Tempi, cicli e istruzioni per funzione (`scripts/perf.py`), e misura sul telefono | `testFrameAnalysis` `testLUT` `testRecorderWhileIdle` `testAudio` `testSpectrum` `testExposureAndZoom` `testPerfLog` | da provare |
| Sicurezza: LUT ostili, manifest privacy, registro limitato (`scripts/security.py`) | `testLUTWithAbsurdSizeIsRejectedWithoutCrashing` `testMalformedLUTIsRejected` `testOversizedLUTFileIsNotLoaded` `testRejectedImportLeavesNothingInTheLibrary` `testPrivacyManifestDeclaresNoTrackingAndTheAPIsUsed` `testAppExposesNothingToOtherApps` | da provare |
