import { queueHeldLink, type IncomingLink } from "./linkRules";

let held: IncomingLink[] = [];

export const holdLink = (link: IncomingLink) => {
  held = queueHeldLink(held, link);
};

export const heldLinks = (): readonly IncomingLink[] => held;

export function takeHeldLinks(): IncomingLink[] {
  const taken = held;
  held = [];
  return taken;
}
