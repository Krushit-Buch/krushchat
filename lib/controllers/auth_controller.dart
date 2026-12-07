import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:krushchat/controllers/onboarding_controller.dart';

import 'package:krushchat/Services/encryption_service.dart';

class AuthController extends GetxController {
  static AuthController get to => Get.find<AuthController>();

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final GetStorage _box = GetStorage();

  final Rx<User?> firebaseUser = Rx<User?>(null);
  final RxBool isLoading = true.obs;
  final RxBool isOnboardingDone = false.obs;

  StreamSubscription<DocumentSnapshot>? _userDocSubscription;
  String? _localSessionId;

  @override
  void onInit() {
    super.onInit();
    // Bind firebaseUser to authStateChanges
    firebaseUser.bindStream(_auth.authStateChanges());
    ever(firebaseUser, _handleAuthChanged);
  }

  @override
  void onClose() {
    _userDocSubscription?.cancel();
    super.onClose();
  }

  Future<void> _handleAuthChanged(User? user) async {
    _userDocSubscription?.cancel();
    _userDocSubscription = null;

    if (user == null) {
      _localSessionId = null;
      isOnboardingDone.value = false;
      isLoading.value = false;
    } else {
      // Check onboarding state
      isOnboardingDone.value = OnboardingController.isDone(user.uid);
      
      // Initialize E2EE Key Pair
      await EncryptionService.instance.initKeyPair(user.uid);

      // Initialize or sync session ID
      await _initSession(user);
      
      isLoading.value = false;
    }
  }

  /// Initialize single-device session
  Future<void> _initSession(User user) async {
    _localSessionId = _box.read<String>('session_${user.uid}');
    if (_localSessionId == null) {
      _localSessionId = DateTime.now().millisecondsSinceEpoch.toString();
      await _box.write('session_${user.uid}', _localSessionId);
    }

    // Register current session in Firestore
    try {
      await _firestore.collection('users').doc(user.uid).set({
        'currentSessionId': _localSessionId,
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Error updating session ID in Firestore: $e');
    }

    // Listen to user document for single-device session invalidation
    _userDocSubscription = _firestore
        .collection('users')
        .doc(user.uid)
        .snapshots()
        .listen((snapshot) async {
      if (snapshot.exists && snapshot.data() != null) {
        final data = snapshot.data() as Map<String, dynamic>;
        final remoteSessionId = data['currentSessionId'];
        
        if (remoteSessionId != null &&
            _localSessionId != null &&
            remoteSessionId != _localSessionId) {
          debugPrint('Session invalidated: logged in on another device.');
          await forceLogoutSingleDevice();
        }
      }
    });
  }

  /// Generate a new session ID upon explicit login/register
  Future<void> updateNewSession(String uid) async {
    _localSessionId = DateTime.now().millisecondsSinceEpoch.toString();
    await _box.write('session_$uid', _localSessionId);
    await _firestore.collection('users').doc(uid).set({
      'currentSessionId': _localSessionId,
    }, SetOptions(merge: true));
  }

  /// Force logout when account is logged in elsewhere
  Future<void> forceLogoutSingleDevice() async {
    _userDocSubscription?.cancel();
    _userDocSubscription = null;
    _localSessionId = null;
    
    await _auth.signOut();

    Get.snackbar(
      'Session Expired',
      'Your account was logged in from another device.',
      snackPosition: SnackPosition.TOP,
      backgroundColor: Colors.redAccent,
      colorText: Colors.white,
      duration: const Duration(seconds: 4),
      margin: const EdgeInsets.all(12),
    );
  }

  /// Mark onboarding done for current user
  void completeOnboarding() {
    final uid = firebaseUser.value?.uid;
    if (uid != null) {
      Get.find<OnboardingController>().markComplete(uid);
      isOnboardingDone.value = true;
    }
  }
}
