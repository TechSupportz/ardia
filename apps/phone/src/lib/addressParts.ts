export type AddressParts = { lead: string; host: string; tail: string };

const WEB_ADDRESS = /^(https?:\/\/)([^/\\?#]*)(.*)$/i;

export function addressParts(address: string): AddressParts {
  const match = WEB_ADDRESS.exec(address);
  if (!match) return { lead: "", host: address, tail: "" };
  const [, scheme, authority, rest] = match;
  const at = authority!.lastIndexOf("@");
  const host = at < 0 ? authority! : authority!.slice(at + 1);
  if (!host) return { lead: "", host: address, tail: "" };
  return { lead: scheme! + (at < 0 ? "" : authority!.slice(0, at + 1)), host, tail: rest! };
}
