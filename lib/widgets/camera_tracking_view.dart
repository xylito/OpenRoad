import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';
import '../providers/robot_provider.dart';

class CameraTrackingView extends ConsumerStatefulWidget {
  const CameraTrackingView({super.key});

  @override
  ConsumerState<CameraTrackingView> createState() => _CameraTrackingViewState();
}

class _CameraTrackingViewState extends ConsumerState<CameraTrackingView> {
  CameraController? _cameraController;
  ObjectDetector? _objectDetector;
  // Model loaded state
  bool _isDetecting = false;
  List<Map<String, dynamic>> _detections = [];
  Map<String, dynamic>? _targetPerson;
  DateTime _lastCommandTime = DateTime.now();
  String? _yoloLoadError;
  DateTime _lastFrameProcessedTime = DateTime.now();
  bool _personPreviouslyDetected = false;
  bool _wasMoving = false;
  int _lostFramesCount = 0;
  double _smoothedThrottle = 0.0;
  double _smoothedSteer = 0.0;
  
  // Camera resolution & stream parameters
  int _imageWidth = 0;
  int _imageHeight = 0;

  bool _isInitializingCamera = false;

  @override
  void initState() {
    super.initState();
    // Google ML Kit is initialized on demand
  }

  Future<void> _initYoloAndCamera() async {
    if (_isInitializingCamera) return;
    _isInitializingCamera = true;

    // 1. Initialize Google ML Kit Object Detector
    if (_objectDetector == null) {
      try {
        final options = ObjectDetectorOptions(
          mode: DetectionMode.single,
          classifyObjects: true,
          multipleObjects: true,
        );
        _objectDetector = ObjectDetector(options: options);
        debugPrint("Google ML Kit Object Detector initialized successfully!");
      } catch (e) {
        debugPrint("ML Kit initialization failed: $e");
        _yoloLoadError = e.toString();
        _objectDetector = null;
      }
    }

    // 2. Initialize Camera
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _isInitializingCamera = false;
        return;
      }

      // Select back camera (or first camera if back is not available/desktop)
      final backCam = cameras.firstWhere(
        (cam) => cam.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCam,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );

      _cameraController = controller;
      await controller.initialize();

      // Force 0.5x Ultra-wide zoom level if supported
      try {
        double minZoom = await controller.getMinZoomLevel();
        await controller.setZoomLevel(minZoom);
      } catch (_) {
        // Zoom adjustment not supported by hardware/driver
      }

      // Start processing frames
      if (mounted && ref.read(controlProvider).yoloTrackingEnabled) {
        setState(() {});
        await controller.startImageStream(_processCameraFrame);
      } else {
        await controller.dispose();
        _cameraController = null;
      }
    } catch (e) {
      debugPrint("Camera initialization failed: $e");
    } finally {
      _isInitializingCamera = false;
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _cleanupCamera() async {
    final controller = _cameraController;
    _cameraController = null;
    if (controller != null) {
      try {
        await controller.stopImageStream();
        await controller.dispose();
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _detections = [];
        _targetPerson = null;
      });
    }
  }

  void _processCameraFrame(CameraImage image) async {
    final controlState = ref.read(controlProvider);
    if (!controlState.yoloTrackingEnabled || _isDetecting || _objectDetector == null) return;

    final now = DateTime.now();
    if (now.difference(_lastFrameProcessedTime).inMilliseconds < 300) return;
    _lastFrameProcessedTime = now;

    _isDetecting = true;
    _imageWidth = image.width;
    _imageHeight = image.height;

    try {
      final int sensorOrientation = _cameraController?.description.sensorOrientation ?? 0;
      final InputImageRotation rotation = InputImageRotationValue.fromRawValue(sensorOrientation) ?? InputImageRotation.rotation0deg;
      final InputImageFormat format = InputImageFormatValue.fromRawValue(image.format.raw) ?? InputImageFormat.nv21;

      // Convert planes to bytes
      final WriteBuffer allBytes = WriteBuffer();
      for (final Plane plane in image.planes) {
        allBytes.putUint8List(plane.bytes);
      }
      final bytes = allBytes.done().buffer.asUint8List();

      final inputImage = InputImage.fromBytes(
        bytes: bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: format,
          bytesPerRow: image.planes[0].bytesPerRow,
        ),
      );

      final List<DetectedObject> detectedObjects = await _objectDetector!.processImage(inputImage);

      if (!mounted) return;

      List<Map<String, dynamic>> parsedDetections = [];
      for (var obj in detectedObjects) {
        final rect = obj.boundingBox;
        
        // Normalize coordinates to 0.0 - 1.0 (relative to image width/height)
        final double xMin = (rect.left / image.width).clamp(0.0, 1.0);
        final double yMin = (rect.top / image.height).clamp(0.0, 1.0);
        final double xMax = (rect.right / image.width).clamp(0.0, 1.0);
        final double yMax = (rect.bottom / image.height).clamp(0.0, 1.0);

        bool isPerson = false;
        String tag = 'object';
        double score = 0.0;

        if (obj.labels.isNotEmpty) {
          final topLabel = obj.labels.first;
          tag = topLabel.text.toLowerCase();
          score = topLabel.confidence;
          // In ML Kit default model, index 0 is Person
          if (tag.contains('person') || tag.contains('human') || topLabel.index == 0) {
            isPerson = true;
            tag = 'person';
          }
        }

        parsedDetections.add({
          'box': [xMin, yMin, xMax, yMax],
          'tag': tag,
          'box_score': score,
          'is_person': isPerson,
        });
      }

      List<Map<String, dynamic>> targetCandidates = [];
      bool isFallback = false;

      final persons = parsedDetections.where((d) => d['tag'] == 'person' || d['is_person'] == true).toList();
      if (persons.isNotEmpty) {
        targetCandidates = persons;
      } else if (parsedDetections.isNotEmpty) {
        targetCandidates = parsedDetections;
        isFallback = true;
      }

      Map<String, dynamic>? selectedPerson;
      if (targetCandidates.isNotEmpty) {
        targetCandidates.sort((a, b) {
          final boxA = a['box'] as List;
          final areaA = (boxA[2] - boxA[0]) * (boxA[3] - boxA[1]);
          final boxB = b['box'] as List;
          final areaB = (boxB[2] - boxB[0]) * (boxB[3] - boxB[1]);
          return areaB.compareTo(areaA);
        });
        selectedPerson = targetCandidates.first;
        if (isFallback) {
          selectedPerson['tag'] = 'target';
        }
      }
      
      // Log target locked/lost status changes to system console
      final bool targetFound = selectedPerson != null;
      if (targetFound != _personPreviouslyDetected) {
        _personPreviouslyDetected = targetFound;
        ref.read(systemLogsProvider.notifier).addLog(
          targetFound 
              ? (isFallback ? "Tracking generic target 🎯" : "Target person locked 🎯")
              : "Target person lost 🔎"
        );
      }

      setState(() {
        _detections = parsedDetections;
        _targetPerson = selectedPerson;
      });

      // Execute tracking logic
      _trackPerson(selectedPerson, controlState);
    } catch (e) {
      debugPrint("ML Kit inference failed: $e");
    } finally {
      _isDetecting = false;
    }
  }

  void _trackPerson(Map<String, dynamic>? person, ControlState control) {
    // Throttle commands to 100ms intervals
    final now = DateTime.now();
    if (now.difference(_lastCommandTime).inMilliseconds < 100) return;
    _lastCommandTime = now;

    int motorL = 0;
    int motorR = 0;

    if (person != null) {
      _lostFramesCount = 0; // Reset target loss frame counter
      final box = person['box'] as List;
      double xMin = box[0].toDouble();
      double yMin = box[1].toDouble();
      double xMax = box[2].toDouble();
      double yMax = box[3].toDouble();

      double centerX = (xMin + xMax) / 2.0;
      double width = xMax - xMin;
      double height = yMax - yMin;
      double area = width * height;

      // Steer: horizontal deviation from center (0.5)
      double errorX = centerX - 0.5;
      double steer = -(errorX * control.yoloKpSteer).clamp(-1.0, 1.0);

      // Throttle: deviation from target size (distance proxy)
      double errorArea = control.yoloTargetArea - area;
      double throttle = (errorArea * control.yoloKpThrottle).clamp(-1.0, 1.0);

      // Reduce deadband to 0.015 to prevent freezing on subtle variations
      if (errorArea.abs() < 0.015) {
        throttle = 0.0;
      }

      // Apply Exponential Moving Average (EMA) low-pass filter for smooth acceleration/steering
      _smoothedThrottle = _smoothedThrottle * 0.6 + throttle * 0.4;
      _smoothedSteer = _smoothedSteer * 0.6 + steer * 0.4;

      double left = _smoothedThrottle + _smoothedSteer;
      double right = _smoothedThrottle - _smoothedSteer;

      int rawL = (left * 200).round();
      int rawR = (right * 200).round();

      // Minimum motor speed offset to overcome static friction (typical DC motors need ~80 PWM to spin)
      const int minPower = 80;
      if (rawL != 0 && rawL.abs() < minPower) {
        rawL = rawL.sign * minPower;
      }
      if (rawR != 0 && rawR.abs() < minPower) {
        rawR = rawR.sign * minPower;
      }

      motorL = rawL.clamp(-200, 200);
      motorR = rawR.clamp(-200, 200);
      _wasMoving = true;
    } else {
      _lostFramesCount++;
      // Coasting: Keep moving at the previous speed for up to 3 frames (~900ms) to bypass temporary drops
      if (_lostFramesCount <= 3 && _wasMoving) {
        return; 
      }

      if (!_wasMoving) return;
      motorL = 0;
      motorR = 0;
      _smoothedThrottle = 0.0;
      _smoothedSteer = 0.0;
      _wasMoving = false;
    }

    // Send control command via BLE
    final bleService = ref.read(robotBleServiceProvider);
    bleService.sendCommand('|MOVE| $motorL $motorR');
  }

  @override
  void dispose() {
    _cameraController?.stopImageStream();
    _cameraController?.dispose();
    _objectDetector?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final yoloEnabled = ref.watch(controlProvider.select((s) => s.yoloTrackingEnabled));

    if (!yoloEnabled) {
      if (_cameraController != null) {
        _cleanupCamera();
      }
      return _buildDisabledPlaceholder();
    }

    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      if (!_isInitializingCamera) {
        _initYoloAndCamera();
      }
      return Container(
        height: 160,
        decoration: BoxDecoration(
          color: const Color(0xFF161B22),
          border: Border.all(color: const Color(0xFF30363D)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Center(
          child: CircularProgressIndicator(color: Color(0xFF58A6FF)),
        ),
      );
    }

    // Layout size params

    return AspectRatio(
      aspectRatio: 4 / 3,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(0xFF161B22),
          border: Border.all(color: const Color(0xFF30363D)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Camera Preview Layer
              Center(
                child: AspectRatio(
                  aspectRatio: _cameraController!.value.aspectRatio,
                  child: CameraPreview(_cameraController!),
                ),
              ),

            // Bounding Box Overlay Layer
            if (_imageWidth > 0 && _imageHeight > 0)
              LayoutBuilder(
                builder: (context, constraints) {
                  final scaleX = constraints.maxWidth;
                  final scaleY = constraints.maxHeight;

                  return Stack(
                    children: _detections.map((det) {
                      final box = det['box'] as List;
                      final isTarget = det == _targetPerson;
                      final double x = box[0] * scaleX;
                      final double y = box[1] * scaleY;
                      final double w = (box[2] - box[0]) * scaleX;
                      final double h = (box[3] - box[1]) * scaleY;

                      return Positioned(
                        left: x,
                        top: y,
                        width: w,
                        height: h,
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: isTarget ? const Color(0xFFDA3637) : const Color(0xFF58A6FF),
                              width: isTarget ? 3.0 : 1.5,
                            ),
                          ),
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Container(
                              color: isTarget ? const Color(0xFFDA3637) : const Color(0xFF58A6FF),
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              child: Text(
                                det['box_score'] > 0
                                    ? '${det['tag']} ${(det['box_score'] * 100).toInt()}%'
                                    : '${det['tag']}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 8,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),

            // Top Status Indicators
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.8),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: _objectDetector == null ? Colors.amber : Colors.red,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _objectDetector == null 
                          ? (_yoloLoadError != null ? 'ML KIT ERR: $_yoloLoadError' : 'ML KIT UNAVAILABLE')
                          : 'ML KIT OBJECT TRACKING',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ));
  }
  Widget _buildDisabledPlaceholder() {
    return Container(
      height: 160,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF161B22),
        border: Border.all(color: const Color(0xFF30363D)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.videocam_off,
              size: 40,
              color: Color(0xFF8B949E),
            ),
            const SizedBox(height: 12),
            const Text(
              'CAMERA STANDBY',
              style: TextStyle(
                color: Color(0xFF8B949E),
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Activate AI Tracking mode to enable camera feed',
              style: TextStyle(
                color: const Color(0xFF8B949E).withOpacity(0.6),
                fontSize: 10,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
