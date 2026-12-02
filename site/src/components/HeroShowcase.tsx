import * as React from "react";
import {
  SegmentedControl,
  SegmentedControlIndicator,
  SegmentedControlItem,
} from "@ui-sdk/react/segmented-control";
import { ExpPlaygroundCard, type PrecompiledCodeBundle } from "./ExpPlaygroundCard";

export interface HeroShowcaseItem {
  id: string;
  label: string;
  category: string;
  tagline: string;
  bundle: PrecompiledCodeBundle;
}

interface HeroShowcaseProps {
  items: HeroShowcaseItem[];
}

export function HeroShowcase({ items }: HeroShowcaseProps) {
  const [selectedId, setSelectedId] = React.useState(items[0]?.id ?? "");
  const active = items.find((i) => i.id === selectedId) ?? items[0];

  if (!active) return null;

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <SegmentedControl
          aria-label="Language highlight examples"
          value={selectedId}
          onValueChange={(next) => {
            if (next) setSelectedId(next);
          }}
          className="flex-wrap"
        >
          <SegmentedControlIndicator />
          {items.map((item) => (
            <SegmentedControlItem key={item.id} value={item.id} className="px-3 py-1.5 text-[12.5px]">
              {item.label}
            </SegmentedControlItem>
          ))}
        </SegmentedControl>

        <span className="font-mono text-[11.5px] text-[var(--ink-muted)]">
          {active.category}
        </span>
      </div>

      <ExpPlaygroundCard
        bundle={active.bundle}
        title={`${active.id}.exp`}
        caption={active.tagline}
        runnable={true}
        showCoreIr={true}
        compact={true}
      />
    </div>
  );
}
