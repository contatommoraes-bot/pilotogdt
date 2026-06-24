import { ReactNode } from "react";
import { AppSidebar } from "@/components/AppSidebar";
import {
  SidebarProvider,
  SidebarInset,
  SidebarTrigger,
} from "@/components/ui/sidebar";

type AppShellProps = {
  children: ReactNode;
  headerActions?: ReactNode;
  insetClassName?: string;
};

/**
 * Shared application shell: collapsible sidebar + sticky top bar with
 * the sidebar trigger. Used by every authenticated screen so navigation
 * looks and behaves the same everywhere.
 */
export function AppShell({
  children,
  headerActions,
  insetClassName,
}: AppShellProps) {
  return (
    <SidebarProvider>
      <AppSidebar />
      <SidebarInset
        className={
          insetClassName ?? "bg-background font-sans"
        }
      >
        <header className="sticky top-0 z-30 flex h-14 items-center gap-3 border-b border-border/60 bg-background/85 px-4 backdrop-blur-md">
          <SidebarTrigger />
          {headerActions ? (
            <div className="ml-auto flex items-center gap-2">
              {headerActions}
            </div>
          ) : null}
        </header>
        {children}
      </SidebarInset>
    </SidebarProvider>
  );
}
