export const ONBOARDING_MIN_WIDTH = 320;
export const ONBOARDING_MAX_WIDTH = 640;

export function onboardingContentWidth(windowWidth: number, leftInset: number, rightInset: number): number {
  const available = Math.max(windowWidth - leftInset - rightInset, 0);
  if (available <= ONBOARDING_MIN_WIDTH) return available;
  return Math.min(ONBOARDING_MAX_WIDTH, Math.max(ONBOARDING_MIN_WIDTH, available));
}
