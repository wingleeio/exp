import {
  Toast,
  ToastDescription,
  ToastRegion,
  ToastTitle,
} from "@ui-sdk/react/toast";
import { CheckCircle2, Info, AlertTriangle, XCircle } from "lucide-react";

export function ToastProvider() {
  return (
    <ToastRegion aria-label="Notifications">
      {(item) => (
        <Toast>
          {item.type === "success" && (
            <CheckCircle2 className="h-4 w-4 shrink-0 text-[var(--accent-pure)]" aria-hidden="true" />
          )}
          {item.type === "error" && (
            <XCircle className="h-4 w-4 shrink-0 text-[var(--accent-danger)]" aria-hidden="true" />
          )}
          {item.type === "warning" && (
            <AlertTriangle className="h-4 w-4 shrink-0 text-[var(--accent-error)]" aria-hidden="true" />
          )}
          {(!item.type || item.type === "info") && (
            <Info className="h-4 w-4 shrink-0 text-[var(--accent-effect)]" aria-hidden="true" />
          )}
          <div className="flex flex-col gap-0.5 min-w-0">
            <ToastTitle />
            <ToastDescription />
          </div>
        </Toast>
      )}
    </ToastRegion>
  );
}
