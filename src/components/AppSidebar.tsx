import { Link, useNavigate, useRouterState } from "@tanstack/react-router";
import { Home, Upload, Map, Users, BarChart3, LogOut, Shield, UsersRound, UserCog, LayoutDashboard, MapPin, ListChecks, Wrench } from "lucide-react";
import {
  Sidebar,
  SidebarContent,
  SidebarFooter,
  SidebarGroup,
  SidebarGroupContent,
  SidebarGroupLabel,
  SidebarHeader,
  SidebarMenu,
  SidebarMenuButton,
  SidebarMenuItem,
} from "@/components/ui/sidebar";
import { supabase } from "@/integrations/supabase/client";
import { useCurrentProfile } from "@/hooks/use-current-profile";

type NavItem = {
  to: string;
  label: string;
  icon: typeof Home;
  adminOnly?: boolean;
  managementOnly?: boolean;
  hideForConsulta?: boolean;
};

const NAV_ITEMS: NavItem[] = [
  { to: "/", label: "Menu Principal", icon: Home, adminOnly: true },
  { to: "/import", label: "Importação", icon: Upload, hideForConsulta: true },
  { to: "/routes", label: "Rotas do Dia", icon: Map },
  { to: "/my-operation", label: "Minha Operação", icon: LayoutDashboard },
  { to: "/technicians-base", label: "Cadastro de Base", icon: Users, hideForConsulta: true },
  { to: "/consolidated-routes", label: "Consolidado", icon: BarChart3 },
  { to: "/team", label: "Gestão de Equipes", icon: UsersRound, managementOnly: true },
  { to: "/operational-areas", label: "Áreas Operacionais", icon: MapPin, managementOnly: true },
  { to: "/downtime-codes", label: "Códigos de Baixa", icon: ListChecks, managementOnly: true },
  { to: "/service-groups", label: "Grupos de OS", icon: ListChecks, managementOnly: true },
  { to: "/admin/technicians", label: "Técnicos (Admin)", icon: Wrench, hideForConsulta: true },
  { to: "/admin-users", label: "Admin / Usuários", icon: Shield, adminOnly: true },
  { to: "/users", label: "Gestão de Usuários", icon: Shield, adminOnly: true },
  { to: "/account", label: "Minha Conta", icon: UserCog },
];

export function AppSidebar() {
  const navigate = useNavigate();
  const pathname = useRouterState({ select: (s) => s.location.pathname });
  const { data: profile } = useCurrentProfile();
  const role = profile?.status === "active" ? String(profile?.role) : null;
  const isAdmin = role === "admin";
  const isManagement = role !== null && ["admin", "gerencia", "coordenacao"].includes(role);
  const isConsulta = role === "consulta";

  const items = NAV_ITEMS.filter((i) => {
    if (i.adminOnly && !isAdmin) return false;
    if (i.managementOnly && !isManagement) return false;
    if (i.hideForConsulta && isConsulta) return false;
    return true;
  });


  async function handleSignOut() {
    await supabase.auth.signOut();
    navigate({ to: "/auth" });
  }

  return (
    <Sidebar collapsible="icon">
      <SidebarHeader>
        <div className="flex items-center gap-2 px-2 py-1.5">
          <div className="flex h-7 w-7 shrink-0 items-center justify-center rounded-md bg-primary text-primary-foreground text-[11px] font-bold tracking-tight">
            G
          </div>
          <span className="truncate text-sm font-semibold tracking-tight text-foreground group-data-[collapsible=icon]:hidden">
            GDT
          </span>
        </div>
      </SidebarHeader>
      <SidebarContent>
        <SidebarGroup>
          <SidebarGroupLabel>Navegação</SidebarGroupLabel>
          <SidebarGroupContent>
            <SidebarMenu>
              {items.map(({ to, label, icon: Icon }) => {
                const active = pathname === to;
                return (
                  <SidebarMenuItem key={to}>
                    <SidebarMenuButton
                      asChild
                      isActive={active}
                      tooltip={label}
                      className={
                        active
                          ? "border-l-[3px] border-l-[#003b71] font-semibold"
                          : ""
                      }
                    >
                      <Link to={to}>
                        <Icon className={active ? "text-[#003b71]" : ""} />
                        <span>{label}</span>
                      </Link>
                    </SidebarMenuButton>
                  </SidebarMenuItem>
                );
              })}
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
      </SidebarContent>
      <SidebarFooter>
        {profile && (
          <div className="px-2 pb-1 text-[11px] text-muted-foreground group-data-[collapsible=icon]:hidden">
            <div className="truncate font-medium text-foreground/80">
              {profile.full_name || profile.email}
            </div>
            <div className="mt-0.5 inline-block rounded-full bg-muted px-2 py-0.5 text-[10px] uppercase tracking-wide">
              {profile.role}
            </div>
          </div>
        )}
        <SidebarMenu>
          <SidebarMenuItem>
            <SidebarMenuButton onClick={handleSignOut} tooltip="Sair">
              <LogOut />
              <span>Sair</span>
            </SidebarMenuButton>
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarFooter>
    </Sidebar>
  );
}
