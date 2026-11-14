import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:mobile_scanner/mobile_scanner.dart';
import '../routes/app_routes.dart';
import 'farmer_detail_screen.dart';

void _log(String message) {
  if (kDebugMode) {
    // ignore: avoid_print
    print(message);
  }
}

class QRScannerScreen extends StatefulWidget {
  const QRScannerScreen({super.key});

  @override
  State<QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<QRScannerScreen> {
  MobileScannerController cameraController = MobileScannerController();
  String? _scannedUrl;
  String? _errorMessage;
  bool _isProcessing = false;

  @override
  void dispose() {
    cameraController.dispose();
    super.dispose();
  }

  void _handleQRCode(BarcodeCapture barcodeCapture) {
    if (_isProcessing) return;

    final List<Barcode> barcodes = barcodeCapture.barcodes;
    if (barcodes.isEmpty) return;

    final String? code = barcodes.first.rawValue;
    if (code == null || code.isEmpty) return;

    // Get scan type
    final String? type = ModalRoute.of(context)?.settings.arguments as String?;
    final String scanType = type == 'farmer' ? 'Farmer' : 'Batch';

    // Log QR scan results (debug only)
    _log('========================================');
    _log('QR CODE SCANNED - $scanType Details');
    _log('========================================');
    _log('Raw QR Code Value: $code');
    _log('Scan Type: $scanType');
    _log('QR Code Length: ${code.length}');

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    cameraController.stop();

    // A farmer's ID-card QR now encodes a GeoJSON FeatureCollection (see
    // backend GeoIdService.buildFarmerGeoJsonFeatureCollection) rather than
    // a bare URL - this is required so WHIMO/LACRA Trace's own scanner
    // (which reads the raw QR text straight into a GeoJSON parser, no HTTP
    // fetch at all) finds valid geometry the moment the card is scanned.
    // farmerId/profileUrl ride at the FeatureCollection root purely for
    // LACRA's own tooling (this screen, FarmerController.search()) to
    // resolve a farmer from the same scan. Try that first; fall back to
    // the legacy "QR encodes the public-profile URL" format for any
    // already-printed old-style card, and to the generic WebView route for
    // anything else scannable (batch QRs, etc.).
    final String? farmerId = type == 'farmer' ? _extractFarmerId(code) : null;

    if (farmerId != null) {
      _log(
        '✅ Farmer QR recognised (id=$farmerId) - opening authenticated detail screen',
      );
      _log('========================================');
      // A farmer's ID-card QR encodes GeoJSON/a profile URL for public
      // (WHIMO) scanning, but inside our OWN app an inspector is already
      // authenticated, so instead of opening that same public endpoint in
      // a bare, token-less WebView (which would make our app see the exact
      // same anonymous GeoID-only response as WHIMO does), route straight
      // to the native, authenticated FarmerDetailScreen - it already calls
      // GET /api/farmers/:id with the inspector's Bearer token and renders
      // the full farmer + farm details that should "already appear" when
      // scanning from within the Farm Mapping Tools app.
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => FarmerDetailScreen(farmerId: farmerId),
        ),
      );
      return;
    }

    // Not a recognised farmer QR (GeoJSON or legacy URL) - fall back to the
    // original "is this a scannable URL" path (e.g. batch QRs).
    final bool isValidUrl = _isValidUrl(code);
    _log('Is Valid URL: $isValidUrl');

    if (isValidUrl) {
      _log('URL Scheme: ${Uri.parse(code).scheme}');
      _log('URL Host: ${Uri.parse(code).host}');
      _log('URL Path: ${Uri.parse(code).path}');
      _log('Full URL: $code');
      _log('✅ Valid URL - Navigating to WebView');
      _log('========================================');

      setState(() {
        _scannedUrl = code;
      });

      Navigator.of(
        context,
      ).pushReplacementNamed(AppRoutes.webview, arguments: code);
    } else {
      _log('❌ Invalid QR Code - Not a recognised farmer QR or valid URL');
      _log('========================================');

      setState(() {
        _errorMessage = type == 'farmer'
            ? 'Invalid farmer QR code. Please scan a valid farmer ID card.'
            : 'Invalid QR code. Please scan a valid URL.';
        _isProcessing = false;
      });
    }
  }

  bool _isValidUrl(String url) {
    try {
      final uri = Uri.parse(url);
      return uri.hasScheme && (uri.scheme == 'http' || uri.scheme == 'https');
    } catch (e) {
      return false;
    }
  }

  // Mirrors the backend's own farmer-QR detection logic
  // (FarmerController.search()): try JSON-parsing the scanned text first
  // and pulling farmerId/profileUrl from a GeoJSON FeatureCollection root
  // (the new format every registration path now generates), then fall
  // back to the legacy URL-regex match
  // (".../public/farmers/<uuid>") for any already-printed old-style card.
  static final RegExp _farmerIdPattern = RegExp(
    r'farmers/([a-f0-9-]{36})',
    caseSensitive: false,
  );

  String? _extractFarmerId(String code) {
    try {
      final dynamic parsed = jsonDecode(code);
      if (parsed is Map) {
        final dynamic rawFarmerId = parsed['farmerId'];
        if (rawFarmerId is String && rawFarmerId.isNotEmpty) {
          // farmerId here is the human-readable "LACRA-XXXXXXXX" code (not
          // a UUID) - FarmerDetailScreen/backend only accept the farmer's
          // UUID as a path param, so resolve via profileUrl instead when
          // present; otherwise fall through to the URL-regex check below
          // in case farmerId itself happens to look like a UUID.
          final match = _farmerIdPattern.firstMatch(rawFarmerId);
          if (match != null) return match.group(1);
        }
        final dynamic rawProfileUrl = parsed['profileUrl'];
        if (rawProfileUrl is String && rawProfileUrl.isNotEmpty) {
          final match = _farmerIdPattern.firstMatch(rawProfileUrl);
          if (match != null) return match.group(1);
        }
      }
    } catch (_) {
      // Not JSON - fall through to the legacy URL-regex match below.
    }
    final match = _farmerIdPattern.firstMatch(code);
    return match?.group(1);
  }

  void _handleBack() {
    cameraController.stop();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final String? type = ModalRoute.of(context)?.settings.arguments as String?;
    final String title = type == 'farmer'
        ? 'Farmer QR Scanner'
        : 'Batch QR Scanner';
    final String info = type == 'farmer'
        ? 'Position the QR code within the frame to scan farmer details'
        : 'Position the QR code within the frame to scan batch details';

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Stack(
        children: [
          // Camera View
          MobileScanner(controller: cameraController, onDetect: _handleQRCode),

          // Overlay with instructions
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.all(16),
              color: Colors.black.withOpacity(0.7),
              child: Column(
                children: [
                  Text(
                    info,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade700,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline, color: Colors.white),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // Scanning frame overlay
          Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF4CAF50), width: 3),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Stack(
                children: [
                  // Corner indicators
                  Positioned(
                    top: 0,
                    left: 0,
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: const BoxDecoration(
                        border: Border(
                          top: BorderSide(color: Color(0xFF4CAF50), width: 4),
                          left: BorderSide(color: Color(0xFF4CAF50), width: 4),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: const BoxDecoration(
                        border: Border(
                          top: BorderSide(color: Color(0xFF4CAF50), width: 4),
                          right: BorderSide(color: Color(0xFF4CAF50), width: 4),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    left: 0,
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: Color(0xFF4CAF50),
                            width: 4,
                          ),
                          left: BorderSide(color: Color(0xFF4CAF50), width: 4),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: Color(0xFF4CAF50),
                            width: 4,
                          ),
                          right: BorderSide(color: Color(0xFF4CAF50), width: 4),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Bottom controls
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.all(24),
              color: Colors.black.withOpacity(0.7),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: const Icon(Icons.flash_on, color: Colors.white),
                    onPressed: () {
                      cameraController.toggleTorch();
                    },
                    tooltip: 'Toggle Flash',
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.flip_camera_ios,
                      color: Colors.white,
                    ),
                    onPressed: () {
                      cameraController.switchCamera();
                    },
                    tooltip: 'Switch Camera',
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: _handleBack,
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
