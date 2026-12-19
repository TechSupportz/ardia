import { useEffect, useState } from "react";
import { heldSwitchValue, type HeldSwitch } from "../../state/page/heldSwitchRules";

const HELD_SWITCH_LIMIT_MS = 2500;

export function useHeldSwitch(value: boolean, onChange: (on: boolean) => void): [boolean, (on: boolean) => void] {
  const [held, setHeld] = useState<HeldSwitch | null>(null);
  const shown = heldSwitchValue(value, held);
  if (held && shown === value) setHeld(null);
  useEffect(() => {
    if (!held) return;
    const late = setTimeout(() => setHeld(null), HELD_SWITCH_LIMIT_MS);
    return () => clearTimeout(late);
  }, [held]);
  const change = (on: boolean) => {
    setHeld(on === value ? null : { from: value, to: on });
    onChange(on);
  };
  return [shown, change];
}
