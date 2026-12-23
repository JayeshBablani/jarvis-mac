# v0.5.0 test report (2026-12-23)

## Tested here (Linux VM, no Swift/macOS SDK)
- Simulated logic tests mirroring VoiceEngine wake rules + router predicates: wake matching 8/8 (hello/hey/oye/bare/mis-hearing/command-before-wake/negative), context deictic detection 5/5, routing simulation 4/4.
- Static: brace balance all Swift files; shell syntax build/make-dmg/sign/make-icon OK; Info.plist parses — version 0.5.0, bundle com.jayeshbablani.jarvis, CFBundleIconFile=AppIcon; AppIcon.icns present (700K) + iconsets + menu-bar template; no TODO/placeholder in new modules (builder-checked); external symbol references cross-checked by builders.
- Upgrade audit: scripts only remove build staging/app bundle, never Application Support; SetupCentre detects installed modules on disk + resume data; settings decodeIfPresent migration; setupCompleted persists.

## Only Jay's M5 can confirm
Compile, mic/recogniser behaviour, ack latency, TTS voice, permissions, context resolution in real apps, icon rendering in Dock/Finder.

## Jay's 5-minute acceptance test
1. Unzip v0.5.0 over ~/Downloads/jarvis-mac → `./make-dmg.sh` → open DMG → drag Jarvis to Applications (Replace). **Verify: Setup Centre shows existing modules Installed, nothing re-downloads; settings/voiceprint still there.**
2. Launch Jarvis, touch nothing → status LISTENING, arc-reactor icon in Dock/menu bar.
3. "hello Jarvis" → instant reactor flip + live caption + "Yes, sir?"
4. "hello Jarvis, Chrome kholo" one breath → Chrome opens, no ack wait.
5. "Oye Jarvis, battery batao" → spoken answer. Interrupt a long reply: "Jarvis, stop".
6. Silence 2 minutes → still LISTENING; "hello Jarvis" works again.
7. Open a YouTube video in Chrome → "ye wali video seekho" → learns, asks a doubt question; answer it.
8. Open a photo → "is photo ka style copy karo"; open another → "ab is photo pe wahi style lagao" → export appears.
9. "script banate hain" → conversational questions; "tum decide karo" → script; "gaali badhao" → dial up.
10. HUD: no tabs, live panels updating, Studios drawer opens studios. Cmd+Option+M mute/unmute.
Send any build errors or failures exactly as shown.
