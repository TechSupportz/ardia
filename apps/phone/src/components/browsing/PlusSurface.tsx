import { useEffect, useState, type ComponentProps } from "react";
import { lookGlassTint } from "../../lib/profileLook";
import { SystemGlass } from "../../platform/systemGlass";
import { usePreferences } from "../../state/settings/store";
import { ChromeSurface, SurfaceInkProvider, useProfileLook, useTheme } from "../ui";
import { useBarSystemGlass } from "./BarGlass";
import { barGlassDarkOverride, barGlassTint, inkOnGlass, isStandardGlassClarity } from "./barGlassRules";
import { GLASS_CLARITY_STANDARD } from "../../state/settings/preferences";

export const plusUsesSystemGlass = (systemGlass: boolean, glass: boolean, solid: boolean, clarity: number = GLASS_CLARITY_STANDARD) =>
  systemGlass && glass && !solid && isStandardGlassClarity(clarity);

export function usePlusSystemGlass() {
  return useBarSystemGlass();
}

export type PlusSurfaceProps = ComponentProps<typeof ChromeSurface> & { tint?: string | null; followsPage?: boolean; onInkChange?: (dark: boolean) => void };

export const plusSurfaceDark = (requested: boolean | undefined, incognito: boolean, themeDark: boolean) => incognito || (requested ?? themeDark);

export function PlusSurface({ tint, followsPage, onInkChange, ...props }: PlusSurfaceProps) {
  const theme = useTheme();
  const look = useProfileLook();
  const native = usePlusSystemGlass();
  const barMatchesPage = usePreferences((p) => p.barMatchesPage);
  const [glassDark, setGlassDark] = useState<boolean | null>(null);
  const incognito = props.incognito ?? false;
  const lockedDark = barGlassDarkOverride(incognito, followsPage ?? barMatchesPage, props.dark, theme.dark);
  const inkDark = native ? inkOnGlass(incognito, glassDark, props.dark ?? theme.dark, lockedDark) : plusSurfaceDark(props.dark, incognito, theme.dark);
  useEffect(() => {
    onInkChange?.(inkDark);
  }, [inkDark, onInkChange]);
  if (!native) return <ChromeSurface {...props} glassTint={tint} />;
  return (
    <SystemGlass
      testID={props.testID}
      collapsable={false}
      style={props.style}
      interactive
      incognito={incognito}
      dark={lockedDark}
      tint={barGlassTint(incognito, tint, lookGlassTint(look))}
      shown={props.shown ?? true}
      shownMs={props.shownMs ?? 0}
      onInkChange={(event) => setGlassDark(event.nativeEvent.dark)}
    >
      <SurfaceInkProvider dark={inkDark}>{props.children}</SurfaceInkProvider>
    </SystemGlass>
  );
}
