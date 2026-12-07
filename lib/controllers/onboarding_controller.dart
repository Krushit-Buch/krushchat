import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

class OnboardingController extends GetxController {
  final _box = GetStorage();

  // Current page index
  final _page = 0.obs;
  int get page => _page.value;

  // Total slides (3 intro + 1 profile setup = 4)
  static const int totalSlides = 3;

  bool get isLastSlide => _page.value == totalSlides - 1;
  bool get isProfileSetup => _page.value == totalSlides;

  void nextPage(PageController pageController) {
    if (_page.value < totalSlides) {
      _page.value++;
      pageController.animateToPage(
        _page.value,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  void skipToProfile(PageController pageController) {
    _page.value = totalSlides;
    pageController.animateToPage(
      totalSlides,
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeInOutCubic,
    );
  }

  void onPageChanged(int index) {
    _page.value = index;
  }

  /// Mark onboarding complete for this specific Firebase uid.
  void markComplete(String uid) {
    _box.write('onboarding_$uid', true);
  }

  /// Check if onboarding has been completed for a given uid.
  static bool isDone(String uid) {
    return GetStorage().read<bool>('onboarding_$uid') == true;
  }
}
