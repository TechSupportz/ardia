export function popoverChecks(root: Pick<Element, "matches">) {
  let supported = false;
  try {
    root.matches(":popover-open");
    supported = true;
  } catch {}
  return {
    isPopoverOpen: (element: Pick<Element, "matches">) => supported && element.matches(":popover-open"),
    inOpenPopover: (element: Pick<Element, "closest">) => supported && !!element.closest("[popover]:popover-open"),
  };
}
