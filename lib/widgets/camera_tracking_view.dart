import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';
import '../providers/robot_provider.dart';

class CameraTrackingView extends ConsumerStatefulWidget {
  const CameraTrackingView({super.key});

  @override
  ConsumerState<CameraTrackingView> createState() => _CameraTrackingViewState();
}

class _CameraTrackingViewState extends ConsumerState<CameraTrackingView> {
  CameraController? _cameraController;
  PoseDetector? _poseDetector;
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

  // 현재 사용 중인 카메라 렌즈 방향 (후면 기본, 셀카 전환 가능)
  CameraLensDirection _lensDirection = CameraLensDirection.back;

  @override
  void initState() {
    super.initState();
    // Google ML Kit is initialized on demand
  }

  // 후면 <-> 전면(셀카) 카메라 전환. YOLO 감지기는 유지하고 카메라만 다시 연다.
  Future<void> _switchCamera() async {
    if (_isInitializingCamera) return;
    _isInitializingCamera = true;
    _lensDirection = _lensDirection == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    if (mounted) setState(() {});
    try {
      final old = _cameraController;
      _cameraController = null;
      if (old != null) {
        try {
          await old.stopImageStream();
        } catch (_) {}
        await old.dispose();
      }

      final cameras = await availableCameras();
      if (cameras.isEmpty) return;
      final cam = cameras.firstWhere(
        (c) => c.lensDirection == _lensDirection,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        cam,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      _cameraController = controller;
      await controller.initialize();
      try {
        await controller.setZoomLevel(await controller.getMinZoomLevel());
      } catch (_) {}

      if (mounted && ref.read(controlProvider).yoloTrackingEnabled) {
        await controller.startImageStream(_processCameraFrame);
      }
    } catch (e) {
      debugPrint("Camera switch failed: $e");
    } finally {
      _isInitializingCamera = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _initYoloAndCamera() async {
    if (_isInitializingCamera) return;
    _isInitializingCamera = true;

    // 1. Initialize Google ML Kit Pose Detector
    if (_poseDetector == null) {
      try {
        final options = PoseDetectorOptions(
          mode: PoseDetectionMode.single,
        );
        _poseDetector = PoseDetector(options: options);
        debugPrint("Google ML Kit Pose Detector initialized successfully!");
      } catch (e) {
        debugPrint("ML Kit Pose Detector initialization failed: $e");
        _yoloLoadError = e.toString();
        _poseDetector = null;
      }
    }

    // 2. Initialize Camera
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _isInitializingCamera = false;
        return;
      }

      // 현재 선택된 렌즈 방향의 카메라 선택 (없으면 첫 번째)
      final backCam = cameras.firstWhere(
        (cam) => cam.lensDirection == _lensDirection,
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
    if (!controlState.yoloTrackingEnabled ||
        _isDetecting ||
        _poseDetector == null)
      return;

    final now = DateTime.now();
    if (now.difference(_lastFrameProcessedTime).inMilliseconds < 300) return;
    _lastFrameProcessedTime = now;

    _isDetecting = true;
    _imageWidth = image.width;
    _imageHeight = image.height;

    try {
      // ⚠️ ML Kit에 넘길 회전값은 '센서 방향'만으로는 부족하다. 기기를 세로/가로로 돌리면
      // 실제 필요한 회전이 달라지므로, iOS는 센서 방향 그대로 쓰고 Android는 현재 기기
      // 방향(deviceOrientation)으로 보정해야 한다. (이걸 안 하면 가로에서 좌우가 상하로 뒤바뀜)
      final camera = _cameraController!.description;
      final int sensorOrientation = camera.sensorOrientation;
      InputImageRotation? rotation;
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
      } else {
        const orientations = {
          DeviceOrientation.portraitUp: 0,
          DeviceOrientation.landscapeLeft: 90,
          DeviceOrientation.portraitDown: 180,
          DeviceOrientation.landscapeRight: 270,
        };
        int compensation =
            orientations[_cameraController!.value.deviceOrientation] ?? 0;
        if (camera.lensDirection == CameraLensDirection.front) {
          compensation = (sensorOrientation + compensation) % 360;
        } else {
          compensation = (sensorOrientation - compensation + 360) % 360;
        }
        rotation = InputImageRotationValue.fromRawValue(compensation);
      }
      rotation ??= InputImageRotation.rotation0deg;
      final InputImageFormat format =
          defaultTargetPlatform == TargetPlatform.android
              ? InputImageFormat.nv21
              : (InputImageFormatValue.fromRawValue(image.format.raw) ??
                  InputImageFormat.nv21);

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

      final List<Pose> poses = await _poseDetector!
          .processImage(inputImage);

      if (!mounted) return;

      List<Map<String, dynamic>> parsedDetections = [];
      for (var pose in poses) {
        double minX = double.infinity;
        double minY = double.infinity;
        double maxX = double.negativeInfinity;
        double maxY = double.negativeInfinity;
        
        int validLandmarksCount = 0;
        for (final landmark in pose.landmarks.values) {
          if (landmark.likelihood > 0.5) {
            if (landmark.x < minX) minX = landmark.x;
            if (landmark.y < minY) minY = landmark.y;
            if (landmark.x > maxX) maxX = landmark.x;
            if (landmark.y > maxY) maxY = landmark.y;
            validLandmarksCount++;
          }
        }

        if (validLandmarksCount < 4) {
          for (final landmark in pose.landmarks.values) {
            if (landmark.likelihood > 0.2) {
              if (landmark.x < minX) minX = landmark.x;
              if (landmark.y < minY) minY = landmark.y;
              if (landmark.x > maxX) maxX = landmark.x;
              if (landmark.y > maxY) maxY = landmark.y;
              validLandmarksCount++;
            }
          }
        }

        if (validLandmarksCount > 0) {
          final box = _translateBoundingBox(
            minX,
            minY,
            maxX,
            maxY,
            image.width,
            image.height,
            rotation,
            _lensDirection,
          );

          double totalLikelihood = 0.0;
          for (final landmark in pose.landmarks.values) {
            totalLikelihood += landmark.likelihood;
          }
          double avgScore = pose.landmarks.isNotEmpty 
              ? totalLikelihood / pose.landmarks.length 
              : 0.0;

          parsedDetections.add({
            'box': box,
            'tag': 'person',
            'box_score': avgScore,
            'is_person': true,
          });
        }
      }

      Map<String, dynamic>? selectedPerson;
      if (parsedDetections.isNotEmpty) {
        parsedDetections.sort((a, b) {
          final boxA = a['box'] as List;
          final areaA = (boxA[2] - boxA[0]) * (boxA[3] - boxA[1]);
          final boxB = b['box'] as List;
          final areaB = (boxB[2] - boxB[0]) * (boxB[3] - boxB[1]);
          return areaB.compareTo(areaA);
        });
        selectedPerson = parsedDetections.first;
      }

      // Log target locked/lost status changes to system console
      final bool targetFound = selectedPerson != null;
      if (targetFound != _personPreviouslyDetected) {
        _personPreviouslyDetected = targetFound;
        ref
            .read(systemLogsProvider.notifier)
            .addLog(
              targetFound
                  ? "Target person locked 🎯"
                  : "Target person lost 🔎",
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
      double steerMag = (errorX * control.yoloKpSteer).clamp(-1.0, 1.0);
      // 후면 카메라: 프리뷰가 반전 안 되므로 사람이 오른쪽이면 오른쪽으로 조향(부호 그대로).
      // 전면(셀카) 카메라: 프리뷰가 좌우 반전되므로 조향 부호도 반대로.
      double steer = _lensDirection == CameraLensDirection.front
          ? -steerMag
          : steerMag;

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

  List<double> _translateBoundingBox(
    double left,
    double top,
    double right,
    double bottom,
    int imageWidth,
    int imageHeight,
    InputImageRotation rotation,
    CameraLensDirection lensDirection,
  ) {
    final double xMin = left;
    final double yMin = top;
    final double xMax = right;
    final double yMax = bottom;

    double normXMin, normYMin, normXMax, normYMax;

    // ⚠️ ML Kit은 iOS와 Android가 랜드마크 좌표 반환 규칙이 다르다.
    //  - iOS: 원본 센서 좌표를 반환 → 회전에 맞춰 축을 스왑(교환)해야 함.
    //  - Android: 이미 회전 보정된(업라이트) 좌표를 반환 → 축 스왑 없이,
    //    회전 90/270에서는 가로/세로 분모만 서로 바꿔주면 됨.
    // (iOS 로직에 그대로 스왑을 적용하면 Android에선 이중 변환되어 박스가 엉뚱한 곳에 감)
    final bool isAndroid = defaultTargetPlatform == TargetPlatform.android;

    if (isAndroid) {
      // Android는 기기 방향 보정된 rotation을 넘겼으므로 ML Kit이 '업라이트' 좌표를 반환.
      // 축 스왑/뒤집기 없이, 회전 90/270이면 가로·세로 기준 크기만 서로 바꿔 정규화한다.
      final bool rotated =
          rotation == InputImageRotation.rotation90deg ||
          rotation == InputImageRotation.rotation270deg;
      final double uprightW = (rotated ? imageHeight : imageWidth).toDouble();
      final double uprightH = (rotated ? imageWidth : imageHeight).toDouble();
      normXMin = xMin / uprightW;
      normXMax = xMax / uprightW;
      normYMin = yMin / uprightH;
      normYMax = yMax / uprightH;
    } else {
      // iOS (기존 동작 유지) — 원본 센서 좌표를 회전에 맞춰 축 스왑
      switch (rotation) {
        case InputImageRotation.rotation90deg:
          normXMin = (imageHeight - yMax) / imageHeight;
          normXMax = (imageHeight - yMin) / imageHeight;
          normYMin = xMin / imageWidth;
          normYMax = xMax / imageWidth;
          break;
        case InputImageRotation.rotation270deg:
          normXMin = yMin / imageHeight;
          normXMax = yMax / imageHeight;
          normYMin = (imageWidth - xMax) / imageWidth;
          normYMax = (imageWidth - xMin) / imageWidth;
          break;
        case InputImageRotation.rotation180deg:
          normXMin = (imageWidth - xMax) / imageWidth;
          normXMax = (imageWidth - xMin) / imageWidth;
          normYMin = (imageHeight - yMax) / imageHeight;
          normYMax = (imageHeight - yMin) / imageHeight;
          break;
        case InputImageRotation.rotation0deg:
          normXMin = xMin / imageWidth;
          normXMax = xMax / imageWidth;
          normYMin = yMin / imageHeight;
          normYMax = yMax / imageHeight;
          break;
      }
    }

    if (lensDirection == CameraLensDirection.front) {
      final tempMin = normXMin;
      normXMin = 1.0 - normXMax;
      normXMax = 1.0 - tempMin;
    }

    return [
      normXMin.clamp(0.0, 1.0),
      normYMin.clamp(0.0, 1.0),
      normXMax.clamp(0.0, 1.0),
      normYMax.clamp(0.0, 1.0),
    ];
  }

  @override
  void dispose() {
    _cameraController?.stopImageStream();
    _cameraController?.dispose();
    _poseDetector?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final yoloEnabled = ref.watch(
      controlProvider.select((s) => s.yoloTrackingEnabled),
    );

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
                                color: isTarget
                                    ? const Color(0xFFDA3637)
                                    : const Color(0xFF58A6FF),
                                width: isTarget ? 3.0 : 1.5,
                              ),
                            ),
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Container(
                                color: isTarget
                                    ? const Color(0xFFDA3637)
                                    : const Color(0xFF58A6FF),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 2,
                                ),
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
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
                          color: _poseDetector == null
                              ? Colors.amber
                              : Colors.red,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _poseDetector == null
                            ? (_yoloLoadError != null
                                  ? 'ML KIT ERR: $_yoloLoadError'
                                  : 'ML KIT UNAVAILABLE')
                            : 'ML KIT POSE TRACKING',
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
              // 카메라 전환(후면 <-> 셀카) 버튼 — 우측 상단
              Positioned(
                top: 8,
                right: 8,
                child: GestureDetector(
                  onTap: _isInitializingCamera ? null : _switchCamera,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.cameraswitch,
                      color: _isInitializingCamera
                          ? Colors.white38
                          : Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
            const Icon(Icons.videocam_off, size: 40, color: Color(0xFF8B949E)),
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
