import 'dart:async';
import 'dart:math';

import 'package:sensors_plus/sensors_plus.dart';

class ShakeDetector {
  final void Function() onPhoneShake;

  static const shakeThresholdGravity = 2.7;
  static const shakeSlopTimeMS = 500;
  static const shakeCountResetTime = 3000;
  final int minimumShakeCount;

  int mShakeTimestamp = DateTime.now().millisecondsSinceEpoch;
  int mShakeCount = 0;

  StreamSubscription? _streamSubscription;

  ShakeDetector.autoStart({
    required this.onPhoneShake,
    required this.minimumShakeCount,
  }) {
    startListening();
  }

  void startListening() {
    _streamSubscription = accelerometerEventStream().listen(
      (AccelerometerEvent event) {
        final gX = event.x / 9.80665;
        final gY = event.y / 9.80665;
        final gZ = event.z / 9.80665;

        // gForce will be close to 1 when there is no movement.
        double gForce = sqrt(gX * gX + gY * gY + gZ * gZ);

        if (gForce > shakeThresholdGravity) {
          var now = DateTime.now().millisecondsSinceEpoch;
          // ignore shake events too close to each other (500ms)
          if (mShakeTimestamp + shakeSlopTimeMS > now) {
            return;
          }

          if (mShakeTimestamp + shakeCountResetTime < now) {
            mShakeCount = 0;
          }

          mShakeTimestamp = now;
          mShakeCount++;

          if (mShakeCount >= minimumShakeCount) {
            mShakeCount = 0;
            onPhoneShake();
          }
        }
      },
      onError: (_) {
        // Not every phone has the sensor. There is nothing to shake then.
      },
    );
  }

  void stopListening() => _streamSubscription?.cancel();
}
