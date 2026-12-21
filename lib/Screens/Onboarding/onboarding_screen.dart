import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:krushchat/controllers/onboarding_controller.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_theme.dart';

import 'onboarding_slides.dart';
import 'profile_setup_step.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final PageController _pageController;
  late final OnboardingController _ctrl;
  final _slides = buildSlides();

  @override
  void initState() {
    super.initState();
    // The root gate swaps screens without routes, so GetX never disposes
    // this controller. A second account onboarding in the same app session
    // would inherit the first one's page (profile step) and get no
    // Skip/Next. Start fresh every time.
    Get.delete<OnboardingController>(force: true);
    _ctrl = Get.put(OnboardingController());
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    Get.delete<OnboardingController>(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<AppColors>()!;

    return Scaffold(
      body: SafeArea(
        child: Obx(() {
          final isProfileSetup = _ctrl.isProfileSetup;
          return Column(
            children: [
              // ── Top bar: Skip / Back ──────────────────────────────────────
              _TopBar(
                ctrl: _ctrl,
                pageController: _pageController,
                colors: colors,
                isProfileSetup: isProfileSetup,
              ),

              // ── Page content ──────────────────────────────────────────────
              Expanded(
                child: PageView(
                  controller: _pageController,
                  physics: isProfileSetup
                      ? const NeverScrollableScrollPhysics()
                      : const BouncingScrollPhysics(),
                  onPageChanged: _ctrl.onPageChanged,
                  children: [
                    // 3 slides
                    ..._slides.map(
                      (s) => _SlidePage(slide: s, colors: colors),
                    ),
                    // Profile setup step
                    SingleChildScrollView(
                      child: ProfileSetupStep(),
                    ),
                  ],
                ),
              ),

              // ── Bottom: Dot indicators + CTA ─────────────────────────────
              if (!isProfileSetup)
                _BottomSection(
                  ctrl: _ctrl,
                  pageController: _pageController,
                  colors: colors,
                  totalSlides: _slides.length,
                ),

              SizedBox(height: 16.h),
            ],
          );
        }),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Top bar
// ─────────────────────────────────────────────────────────────────────────────

class _TopBar extends StatelessWidget {
  final OnboardingController ctrl;
  final PageController pageController;
  final AppColors colors;
  final bool isProfileSetup;

  const _TopBar({
    required this.ctrl,
    required this.pageController,
    required this.colors,
    required this.isProfileSetup,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 8.h),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Logo badge
          Container(
            padding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 6.h),
            decoration: BoxDecoration(
              color: colors.brandTeal.withAlpha(15),
              borderRadius: BorderRadius.circular(20.r),
              border: Border.all(color: colors.brandTeal.withAlpha(40)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.chat_bubble_rounded,
                    color: colors.brandTeal, size: 14.r),
                SizedBox(width: 5.w),
                Text(
                  'KrushChat',
                  style: TextStyle(
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w700,
                    color: colors.brandTeal,
                  ),
                ),
              ],
            ),
          ),
          // Skip button (only visible on slides, not profile step)
          AnimatedOpacity(
            opacity: isProfileSetup ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 300),
            child: TextButton(
              onPressed: isProfileSetup
                  ? null
                  : () => ctrl.skipToProfile(pageController),
              style: TextButton.styleFrom(
                padding:
                    EdgeInsets.symmetric(horizontal: 14.w, vertical: 6.h),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20.r),
                  side: BorderSide(
                    color: colors.textSecondary.withAlpha(80),
                  ),
                ),
              ),
              child: Text(
                'Skip',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 13.sp,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Slide page
// ─────────────────────────────────────────────────────────────────────────────

class _SlidePage extends StatelessWidget {
  final SlideData slide;
  final AppColors colors;

  const _SlidePage({required this.slide, required this.colors});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 28.w),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Illustration
          slide.illustrationBuilder(colors),

          SizedBox(height: 48.h),

          // Title
          Text(
            slide.title,
            style: textTheme.headlineMedium?.copyWith(
              color: colors.textPrimary,
              fontWeight: FontWeight.w800,
              fontSize: 26.sp,
              height: 1.2,
            ),
            textAlign: TextAlign.center,
          ),

          SizedBox(height: 14.h),

          // Subtitle
          Text(
            slide.subtitle,
            style: textTheme.bodyLarge?.copyWith(
              color: colors.textSecondary,
              height: 1.55,
              fontSize: 15.sp,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom section — dots + CTA button
// ─────────────────────────────────────────────────────────────────────────────

class _BottomSection extends StatelessWidget {
  final OnboardingController ctrl;
  final PageController pageController;
  final AppColors colors;
  final int totalSlides;

  const _BottomSection({
    required this.ctrl,
    required this.pageController,
    required this.colors,
    required this.totalSlides,
  });

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final currentPage = ctrl.page;
      final isLast = ctrl.isLastSlide;

      return Padding(
        padding: EdgeInsets.symmetric(horizontal: 28.w),
        child: Column(
          children: [
            // Dot indicators
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(totalSlides, (i) {
                final isActive = i == currentPage;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeInOut,
                  margin: EdgeInsets.symmetric(horizontal: 4.w),
                  width: isActive ? 28.w : 8.w,
                  height: 8.h,
                  decoration: BoxDecoration(
                    color: isActive
                        ? colors.brandTeal
                        : colors.textSecondary.withAlpha(60),
                    borderRadius: BorderRadius.circular(4.r),
                  ),
                );
              }),
            ),

            SizedBox(height: 28.h),

            // CTA button
            SizedBox(
              width: double.infinity,
              height: 56.h,
              child: ElevatedButton(
                onPressed: () => ctrl.nextPage(pageController),
                style: ElevatedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  ),
                  padding: EdgeInsets.zero,
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                ),
                child: Ink(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [colors.brandTeal, colors.primary],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    ),
                    borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                    boxShadow: [
                      BoxShadow(
                        color: colors.brandTeal.withAlpha(80),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      child: isLast
                          ? Row(
                              key: const ValueKey('setup'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Set Up Profile',
                                  style: TextStyle(
                                    fontSize: 16.sp,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                SizedBox(width: 8.w),
                                const Icon(Icons.person_add_rounded,
                                    color: Colors.white, size: 20),
                              ],
                            )
                          : Row(
                              key: const ValueKey('next'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Next',
                                  style: TextStyle(
                                    fontSize: 16.sp,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                SizedBox(width: 8.w),
                                const Icon(Icons.arrow_forward_rounded,
                                    color: Colors.white, size: 20),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}
