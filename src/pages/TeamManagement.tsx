import { useMemo, useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Badge } from "@/components/ui/badge";
import {
  listTeamUsers,
  listTeamTechnicians,
  listAssignments,
  assignTechnician,
  unassignTechnician,
  listTeamAuditLog,
  type TeamUser,
  type TeamTechnician,
  type AssignmentRow,
} from "@/lib/api/team-management.functions";

const MANAGEMENT_ROLES = new Set(["admin", "gerencia", "coordenacao"]);

export default function TeamManagementPage() {
  const navigate = useNavigate();
  const { data: me, isLoading: meLoading } = useCurrentProfile();
  const canManage =
    !!me && me.status === "active" && MANAGEMENT_ROLES.has(String(me.role));

  if (!meLoading && !canManage) {
    navigate({ to: "/routes" });
    return null;
  }

  return (
    <AppShell>
      <main className="container mx-auto px-6 py-8 space-y-6">
        <header>
          <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
            Administração
          </p>
          <h1 className="mt-1 text-[24px] font-semibold leading-8 text-foreground">
            Gestão de Equipes
          </h1>
          <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
            Vincule técnicos aos usuários. Os vínculos preparam a Fase 2 (escopo
            por equipe nas telas operacionais) — nesta fase nenhuma tela é
            filtrada ainda.
          </p>
        </header>
        <AssignmentManager />
        <AuditCard />
      </main>
    </AppShell>
  );
}

function AssignmentManager() {
  const qc = useQueryClient();
  const usersFn = useServerFn(listTeamUsers);
  const techsFn = useServerFn(listTeamTechnicians);
  const assignFn = useServerFn(listAssignments);
  const addFn = useServerFn(assignTechnician);
  const removeFn = useServerFn(unassignTechnician);

  const users = useQuery({ queryKey: ["team-users"], queryFn: () => usersFn() });
  const techs = useQuery({ queryKey: ["team-techs"], queryFn: () => techsFn() });
  const assigns = useQuery({ queryKey: ["team-assigns"], queryFn: () => assignFn() });

  const [selectedUserId, setSelectedUserId] = useState<string>("");
  const [userFilter, setUserFilter] = useState("");
  const [techFilter, setTechFilter] = useState("");

  const usersById = useMemo(() => {
    const m = new Map<string, TeamUser>();
    (users.data ?? []).forEach((u) => m.set(u.id, u));
    return m;
  }, [users.data]);
  const techsById = useMemo(() => {
    const m = new Map<string, TeamTechnician>();
    (techs.data ?? []).forEach((t) => m.set(t.id, t));
    return m;
  }, [techs.data]);

  const filteredUsers = useMemo(() => {
    const q = userFilter.trim().toLowerCase();
    return (users.data ?? []).filter(
      (u) =>
        !q ||
        u.email.toLowerCase().includes(q) ||
        (u.full_name ?? "").toLowerCase().includes(q) ||
        String(u.role).toLowerCase().includes(q),
    );
  }, [users.data, userFilter]);

  const selectedUserAssignments = useMemo(() => {
    if (!selectedUserId) return [] as AssignmentRow[];
    return (assigns.data ?? []).filter((a) => a.user_profile_id === selectedUserId);
  }, [assigns.data, selectedUserId]);

  const assignedTechIds = useMemo(
    () => new Set(selectedUserAssignments.filter((a) => a.active).map((a) => a.technician_id)),
    [selectedUserAssignments],
  );

  const availableTechs = useMemo(() => {
    const q = techFilter.trim().toLowerCase();
    return (techs.data ?? []).filter(
      (t) =>
        !assignedTechIds.has(t.id) &&
        (!q || t.technician_name.toLowerCase().includes(q)),
    );
  }, [techs.data, assignedTechIds, techFilter]);

  const addMut = useMutation({
    mutationFn: (technician_id: string) =>
      addFn({ data: { user_profile_id: selectedUserId, technician_id } }),
    onSuccess: () => {
      toast.success("Técnico vinculado.");
      qc.invalidateQueries({ queryKey: ["team-assigns"] });
      qc.invalidateQueries({ queryKey: ["team-audit"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const removeMut = useMutation({
    mutationFn: (assignment_id: string) => removeFn({ data: { assignment_id } }),
    onSuccess: () => {
      toast.success("Vínculo inativado.");
      qc.invalidateQueries({ queryKey: ["team-assigns"] });
      qc.invalidateQueries({ queryKey: ["team-audit"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const selectedUser = selectedUserId ? usersById.get(selectedUserId) : undefined;

  return (
    <div className="grid gap-4 lg:grid-cols-12">
      <Card className="lg:col-span-4">
        <CardHeader>
          <CardTitle>Usuários</CardTitle>
          <CardDescription>Selecione para gerenciar vínculos.</CardDescription>
        </CardHeader>
        <CardContent className="space-y-3">
          <Input
            placeholder="Filtrar por nome, e-mail ou perfil"
            value={userFilter}
            onChange={(e) => setUserFilter(e.target.value)}
          />
          <div className="max-h-[420px] overflow-y-auto rounded-md border">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>Usuário</TableHead>
                  <TableHead>Perfil</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {users.isLoading ? (
                  <TableRow>
                    <TableCell colSpan={2} className="text-sm text-muted-foreground">
                      Carregando...
                    </TableCell>
                  </TableRow>
                ) : filteredUsers.length === 0 ? (
                  <TableRow>
                    <TableCell colSpan={2} className="text-sm text-muted-foreground">
                      Nenhum usuário encontrado.
                    </TableCell>
                  </TableRow>
                ) : (
                  filteredUsers.map((u) => {
                    const active = u.id === selectedUserId;
                    const activeCount = (assigns.data ?? []).filter(
                      (a) => a.user_profile_id === u.id && a.active,
                    ).length;
                    return (
                      <TableRow
                        key={u.id}
                        className={
                          active ? "cursor-pointer bg-muted" : "cursor-pointer hover:bg-muted/50"
                        }
                        onClick={() => setSelectedUserId(u.id)}
                      >
                        <TableCell>
                          <div className="text-sm font-medium">
                            {u.full_name || u.email}
                          </div>
                          <div className="text-xs text-muted-foreground">{u.email}</div>
                          <div className="mt-1 text-[11px] text-muted-foreground">
                            {activeCount} técnico(s) vinculado(s)
                          </div>
                        </TableCell>
                        <TableCell>
                          <Badge variant="secondary">{u.role}</Badge>
                        </TableCell>
                      </TableRow>
                    );
                  })
                )}
              </TableBody>
            </Table>
          </div>
        </CardContent>
      </Card>

      <Card className="lg:col-span-8">
        <CardHeader>
          <CardTitle>
            Técnicos vinculados
            {selectedUser ? ` — ${selectedUser.full_name || selectedUser.email}` : ""}
          </CardTitle>
          <CardDescription>
            {selectedUser
              ? "Adicione ou remova técnicos. Remover apenas inativa o vínculo (mantém histórico)."
              : "Selecione um usuário à esquerda."}
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          {!selectedUser ? (
            <p className="text-sm text-muted-foreground">Nenhum usuário selecionado.</p>
          ) : (
            <>
              <div>
                <h3 className="mb-2 text-sm font-semibold">Vínculos atuais</h3>
                <div className="rounded-md border">
                  <Table>
                    <TableHeader>
                      <TableRow>
                        <TableHead>Técnico</TableHead>
                        <TableHead>Status</TableHead>
                        <TableHead className="w-[120px]">Ação</TableHead>
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {selectedUserAssignments.length === 0 ? (
                        <TableRow>
                          <TableCell colSpan={3} className="text-sm text-muted-foreground">
                            Sem vínculos para este usuário.
                          </TableCell>
                        </TableRow>
                      ) : (
                        selectedUserAssignments.map((a) => {
                          const t = techsById.get(a.technician_id);
                          return (
                            <TableRow key={a.id}>
                              <TableCell>{t?.technician_name ?? a.technician_id}</TableCell>
                              <TableCell>
                                {a.active ? (
                                  <Badge>Ativo</Badge>
                                ) : (
                                  <Badge variant="destructive">Inativo</Badge>
                                )}
                              </TableCell>
                              <TableCell>
                                {a.active ? (
                                  <Button
                                    size="sm"
                                    variant="outline"
                                    disabled={removeMut.isPending}
                                    onClick={() => removeMut.mutate(a.id)}
                                  >
                                    Remover
                                  </Button>
                                ) : (
                                  <Button
                                    size="sm"
                                    variant="outline"
                                    disabled={addMut.isPending}
                                    onClick={() => addMut.mutate(a.technician_id)}
                                  >
                                    Reativar
                                  </Button>
                                )}
                              </TableCell>
                            </TableRow>
                          );
                        })
                      )}
                    </TableBody>
                  </Table>
                </div>
              </div>

              <div>
                <h3 className="mb-2 text-sm font-semibold">Adicionar técnico</h3>
                <div className="flex flex-col gap-2 sm:flex-row">
                  <Input
                    placeholder="Filtrar técnico"
                    value={techFilter}
                    onChange={(e) => setTechFilter(e.target.value)}
                    className="sm:max-w-xs"
                  />
                  <Select
                    onValueChange={(v) => {
                      if (v) addMut.mutate(v);
                    }}
                  >
                    <SelectTrigger className="sm:max-w-md">
                      <SelectValue placeholder="Escolher técnico para vincular..." />
                    </SelectTrigger>
                    <SelectContent>
                      {availableTechs.length === 0 ? (
                        <SelectItem value="__none" disabled>
                          Nenhum técnico disponível
                        </SelectItem>
                      ) : (
                        availableTechs.map((t) => (
                          <SelectItem key={t.id} value={t.id}>
                            {t.technician_name}
                          </SelectItem>
                        ))
                      )}
                    </SelectContent>
                  </Select>
                </div>
              </div>
            </>
          )}
        </CardContent>
      </Card>
    </div>
  );
}

function AuditCard() {
  const auditFn = useServerFn(listTeamAuditLog);
  const { data, isLoading } = useQuery({
    queryKey: ["team-audit"],
    queryFn: () => auditFn({ data: { limit: 50 } }),
  });

  return (
    <Card>
      <CardHeader>
        <CardTitle>Auditoria recente</CardTitle>
        <CardDescription>Últimas 50 alterações de perfil/vínculo.</CardDescription>
      </CardHeader>
      <CardContent>
        {isLoading ? (
          <p className="text-sm text-muted-foreground">Carregando...</p>
        ) : (
          <div className="overflow-x-auto">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>Quando</TableHead>
                  <TableHead>Ação</TableHead>
                  <TableHead>Detalhes</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {(data ?? []).length === 0 ? (
                  <TableRow>
                    <TableCell colSpan={3} className="text-sm text-muted-foreground">
                      Sem registros.
                    </TableCell>
                  </TableRow>
                ) : (
                  (data ?? []).map((e) => (
                    <TableRow key={e.id}>
                      <TableCell className="whitespace-nowrap text-xs">
                        {new Date(e.created_at).toLocaleString("pt-BR")}
                      </TableCell>
                      <TableCell className="text-xs">
                        <Badge variant="outline">{e.action}</Badge>
                      </TableCell>
                      <TableCell className="font-mono text-[11px] text-muted-foreground">
                        {JSON.stringify(e.details)}
                      </TableCell>
                    </TableRow>
                  ))
                )}
              </TableBody>
            </Table>
          </div>
        )}
      </CardContent>
    </Card>
  );
}
