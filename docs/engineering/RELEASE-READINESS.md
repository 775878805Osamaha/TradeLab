# RELEASE-READINESS

EP39 BLOCKED. Target com.tradelab.integratedpreview.ctrader Galaxy S20 Android 13 ARM64. Verify generated variant, installed versionCode and certificate, data-preserving update and device performance. No APK approval.

Source checks: flutter_app/tool/engineering_preview/preview_ctrader_android.py sets the integrated .ctrader ID. The no-APK ABI artifact uses com.tradelab.engineeringpreview34 before transformation. build-engineering-preview-37.yml uses 0.57.0 and 570000 + run number plus 2000 ARM64 offset. Older build-tradelab-integrated-preview.yml targets a different package. Neither proves the installed EP38 version or certificate. Do not reuse old build triggers. Preserve existing signing, data and package.
