import * as React from "react";
import {
  SegmentedControl,
  SegmentedControlIndicator,
  SegmentedControlItem,
} from "@ui-sdk/react/segmented-control";
import { Moon, Sun } from "lucide-react";

type ThemeMode = "dark" | "light";

export function ThemeToggle() {
  const [theme, setTheme] = React.useState<ThemeMode>("dark");

  React.useEffect(() => {
    const current = document.documentElement.dataset.theme;
    if (current === "light" || current === "dark") {
      setTheme(current);
    }
  }, []);

  const handleChange = (next: string | null) => {
    if (next !== "dark" && next !== "light") return;
    setTheme(next);
    document.documentElement.dataset.theme = next;
    try {
      localStorage.setItem("exp-theme", next);
    } catch {
      // ignore storage restrictions
    }
  };

  return (
    <SegmentedControl
      aria-label="Color theme"
      value={theme}
      onValueChange={handleChange}
      className="h-8"
    >
      <SegmentedControlIndicator />
      <SegmentedControlItem value="dark" aria-label="Dark theme" title="Dark theme">
        <Moon className="h-3.5 w-3.5" aria-hidden="true" />
      </SegmentedControlItem>
      <SegmentedControlItem value="light" aria-label="Light theme" title="Light theme">
        <Sun className="h-3.5 w-3.5" aria-hidden="true" />
      </SegmentedControlItem>
    </SegmentedControl>
  );
}
