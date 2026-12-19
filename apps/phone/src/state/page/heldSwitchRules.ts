export type HeldSwitch = { from: boolean; to: boolean };

export const heldSwitchValue = (value: boolean, held: HeldSwitch | null): boolean => (held && value === held.from ? held.to : value);
