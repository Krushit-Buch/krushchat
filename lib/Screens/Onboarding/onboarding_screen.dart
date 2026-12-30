import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:krushchat/controllers/onboarding_controller.dart';
import 'package:krushchat/theme/app_colors.dart';
import 'package:krushchat/theme/app_text_styles.dart';
import 'package:krushchat/theme/app_theme.dart';
import 'package:krushchat/widgets/seal_mark.dart';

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
      backgroundColor: colors.surface,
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
                      : const PageScrollPhysics(),
                  onPageChanged: _ctrl.onPageChanged,
                  children: [
                    // 3 slides
                    ..._slides.map((s) => _SlidePage(slide: s, colors: colors)),
                    // Profile setup step
                    SingleChildScrollView(child: ProfileSetupStep()),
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

              const SizedBox(height: 16),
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
      padding: const EdgeInsets.fromLTRB(24, 4, 12, 4),
      child: Row(
        children: [
          SealGlyph(size: 20, color: colors.textPrimary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'KrushChat',
              style: AppTextStyles.titleMedium.copyWith(
                color: colors.textPrimary,
              ),
            ),
          ),
          // Skip: only on the slides, not the profile step. Kept in layout
          // so the wordmark doesn't shift.
          Visibility(
            visible: !isProfileSetup,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: TextButton(
              onPressed: isProfileSetup
                  ? null
                  : () => ctrl.skipToProfile(pageController),
              style: TextButton.styleFrom(
                foregroundColor: colors.textSecondary,
                minimumSize: const Size(48, 48),
              ),
              child: const Text('Skip'),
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
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              slide.illustrationBuilder(colors),
              const SizedBox(height: 40),
              Semantics(
                header: true,
                child: Text(
                  slide.title,
                  style: AppTextStyles.displayLarge.copyWith(
                    color: colors.textPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Text(
                  slide.subtitle,
                  style: AppTextStyles.bodyLarge.copyWith(
                    color: colors.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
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
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          children: [
            // Page dots: position, not decoration.
            Semantics(
              label: 'Page ${currentPage + 1} of $totalSlides',
              excludeSemantics: true,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(totalSlides, (i) {
                  final isActive = i == currentPage;
                  return AnimatedContainer(
                    duration: AppTheme.durationMedium,
                    curve: AppTheme.curve,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: isActive ? 20 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: isActive
                          ? colors.textPrimary
                          : colors.textMuted.withAlpha(80),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => ctrl.nextPage(pageController),
                child: Text(isLast ? 'Set up profile' : 'Next'),
              ),
            ),
          ],
        ),
      );
    });
  }
}
