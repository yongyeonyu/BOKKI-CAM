# BNM8C2R5D7 — BOKKI CAM website / store readback

2026-10-08. Current store version 1.0.3 / build16 / WAITING_FOR_REVIEW; original review submission and build relationship preserved.

## Applied

App Store Connect ko/en-US name: BOKKI CAM. Existing descriptions and promotional text retain feature wording with brand and support email replaced. Marketing URL https://bokkiyaw.com/products/cam/; Support URL https://bokkiyaw.com/support/cam/; Privacy Policy URL https://bokkiyaw.com/privacy/cam/. Review contact support@bokkiyaw.com; copyright 2026 BOKKI CAM. All PATCH responses200 and independent GET readback PASS. Review notes retain the HealthKit-removal explanation and clarify that existing build16 still displays YYY CAM. No build replacement, cancellation or re-submission.

Local source: app/lock-screen extension/control extension/Watch display text, permission prompts, iCloud display name, alert/settings and app-intent descriptions changed. Camera Settings now links to the product/support/privacy pages and support email. Bundle IDs, entitlements, user-default keys, queue/storage paths and the existing ShotGuide MultiCam album name stay unchanged to preserve existing data and album reuse. No support@taption.app or Notion URL was present in the reviewed active app sources. Store used builday365@gmail.com and GitHub Pages URLs; those were replaced. Historical release documents are preserved.

## Website technical review

All four supplied URLs, including /privacy/website/, returned HTTP200 and public content. Reviewed against submitted-build source: PhotoKit selected-file/cloud access, location tagging and HUD, MapLibre/OpenFreeMap map/font requests, Core Motion, user-triggered diagnostic export through iCloud Drive with local-share fallback, optional local quality samples, local queues/recovery files, Photos/iCloud retention and explicit QR URL opening. The published technical descriptions are consistent with those paths. The app privacy manifest declares no tracking; this is not a blanket claim that no network request occurs. No new approval, public launch, pricing, hardware capability or legal-compliance claim was inferred.

## Exact website correction to apply

On product, support and app-privacy pages, replace wording that describes the *current App Store name* as YYY CAM. Suggested English:

> The App Store listing is named BOKKI CAM. The currently submitted version 1.0.3 (build 16) still displays YYY CAM on the device. The updated in-app name will be included in a future build. The app remains under App Store review.

This applies to phrases such as “Currently submitted to the App Store as YYY CAM”, “Submitted as YYY CAM”, and “currently submitted ... under the display name YYY CAM”. Keep the distinction from the binary, which has not been replaced. All general product/title/demo labels should be exactly BOKKI CAM. The generated feature artwork still contains title-case “Bokki Cam”; changing website text does not edit the raster typography. Those files remain illustrative artwork, not actual submitted-build screenshots, and were not overwritten in this task.

Website hosting, email routing, support retention and legal operator practices are managed by the website owner and cannot be verified from camera source. This task did not test email delivery or edit/publish website sources.

## Pending

No field was rejected due to review state. The device display-name change requires a future app binary; build16 in App Store Connect and its original archive were preserved. Local signed Debug build PASS and codesign PASS. iPhone11/iPhone18 were disconnected, so device installation, home-screen name, Settings link taps and system permission-prompt rendering remain unverified. No simulator was created or used; no user data changed; no commit/push/new TestFlight build.

Full local evidence: `/private/tmp/SG2801-devlogs/BNM8C2R5D7/`; reproduction build command: `build-command.txt`; final output: `build-final.log`; readbacks: `store-verification.json`, `local-verification.json`, `website-verification.json`.
