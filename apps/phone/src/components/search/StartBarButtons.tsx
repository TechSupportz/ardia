import { StyleSheet } from "react-native";
import { haptics } from "../../state/app/haptics";
import { barGlyphLayout, capsule, controlSize, PlateSystemGlyph, PressInPlace, type SymbolName } from "../ui";
import { PressedGlyph } from "../ui/PressInPlace";
import { SF_SYMBOL_NAMES } from "../ui/sfSymbolNames";
import { BarGlass } from "../browsing/BarGlass";
import { FadingGlyphs, type ChromeFade } from "../tabs/ChromeButtons";
import { NoticeDot, dotBesideGlyph, withUpdateWords } from "../settings/UpdateDot";

type StartBarLook = { dark: boolean; incognito: boolean };

export function StartCircleButton({ icon, label, testID, diameter = controlSize.bar, dark, incognito, dot = false, onPress, onPressIn, glassShown, glassShownMs, glyphFade }: StartBarLook & ChromeFade & { icon: SymbolName; label: string; testID: string; diameter?: number; dot?: boolean; onPress: () => void; onPressIn?: () => void }) {
  const size = { width: diameter, height: diameter };
  const { pointSize, weight, side } = barGlyphLayout.circle;
  return (
    <PressInPlace label={withUpdateWords(label, dot)} onPress={onPress} onPressIn={onPressIn ? () => pressIn(onPressIn) : haptics.barPress} dims="glyph" scales={false} round style={[styles.centered, size]}>
      <BarGlass testID={testID} shape="circle" cornerRadius={capsule(diameter)} incognito={incognito} dark={dark} followsPage={false} shown={glassShown} shownMs={glassShownMs} style={[styles.centered, size]}>
        <FadingGlyphs pointerEvents="none" fade={glyphFade} style={styles.centered}>
          <PressedGlyph style={styles.centered}>
            <PlateSystemGlyph testID={`${testID}Glyph`} systemName={SF_SYMBOL_NAMES[icon] ?? "circle"} pointSize={pointSize} weight={weight} name={icon} size={side} />
          </PressedGlyph>
        </FadingGlyphs>
      </BarGlass>
      {dot ? (
        <FadingGlyphs testID={`${testID}DotFade`} pointerEvents="none" fade={glyphFade} style={styles.dotLayer}>
          <NoticeDot style={dotBesideGlyph(diameter)} />
        </FadingGlyphs>
      ) : null}
    </PressInPlace>
  );
}

function pressIn(prepare: () => void) {
  haptics.barPress();
  prepare();
}

const styles = StyleSheet.create({
  centered: { alignItems: "center", justifyContent: "center" },
  dotLayer: { position: "absolute", top: 0, right: 0, bottom: 0, left: 0 },
});
