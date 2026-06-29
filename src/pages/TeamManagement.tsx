import { useMemo, useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Checkbox } from "@/components/ui/checkbox";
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
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { Badge } from "@/components/ui/badge";
import {
  listTeamUsers,
  listTeamTechnicians,
  listAssignments,
  assignTechniciansBatch,
  unassignTechnician,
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
            Vincule técnicos aos usuários. Um técnico pode ser vinculado a mais
            de um usuário (ex.: cobertura por ausência do responsável principal).
          </p>
        </header>
        <AssignmentManager />
      </main>
    </AppShell>
  );
}

function AssignmentManager() {
  const qc = useQueryClient();
  const usersFn = useServerFn(listTeamUsers);
  const techsFn = useServerFn(listTeamTechnicians);
  const assignFn = useServerFn(listAssignments);
  const addBatchFn = useServerFn(assignTechniciansBatch);
  const removeFn = useServerFn(unassignTechnician);

  const users = useQuery({ queryKey: ["team-users"], queryFn: () => usersFn() });
  const techs = useQuery({ queryKey: ["team-techs"], queryFn: () => techsFn() });
  const assigns = useQuery({ queryKey: ["team-assigns"], queryFn: () => assignFn() });

  const [selectedUserId, setSelectedUserId] = useState<string>("");
  const [userFilter, setUserFilter] = useState("");
  const [techFilter, setTechFilter] = useState("");
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [confirmOpen, setConfirmOpen] = useState(false);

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

  // technician_id -> list of user_profile_ids that already have an ACTIVE assignment
  const activeAssignedUsersByTech = useMemo(() => {
    const m = new Map<string, string[]>();
    (assigns.data ?? []).forEach((a) => {
      if (!a.active) return;
      const arr = m.get(a.technician_id) ?? [];
      arr.push(a.user_profile_id);
      m.set(a.technician_id, arr);
    });
    return m;
  }, [assigns.data]);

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

  const activeAssignedToSelected = useMemo(
    () => new Set(selectedUserAssignments.filter((a) => a.active).map((a) => a.technician_id)),
    [selectedUserAssignments],
  );

  const availableTechs = useMemo(() => {
    const q = techFilter.trim().toLowerCase();
    return (techs.data ?? [])
      .filter((t) => !activeAssignedToSelected.has(t.id))
      .filter((t) => !q || t.technician_name.toLowerCase().includes(q));
  }, [techs.data, activeAssignedToSelected, techFilter]);

  // Reset pick state when changing user
  const onSelectUser = (id: string) => {
    setSelectedUserId(id);
    setPicked(new Set());
    setTechFilter("");
  };

  const togglePick = (tid: string) => {
    setPicked((prev) => {
      const next = new Set(prev);
      if (next.has(tid)) next.delete(tid);
      else next.add(tid);
      return next;
    });
  };

  const toggleAllVisible = (checked: boolean) => {
    setPicked((prev) => {
      const next = new Set(prev);
      availableTechs.forEach((t) => {
        if (checked) next.add(t.id);
        else next.delete(t.id);
      });
      return next;
    });
  };

  const allVisibleChecked =
    availableTechs.length > 0 && availableTechs.every((t) => picked.has(t.id));

  const addBatchMut = useMutation({
    mutationFn: (technician_ids: string[]) =>
      addBatchFn({ data: { user_profile_id: selectedUserId, technician_ids } }),
    onSuccess: (res) => {
      const parts: string[] = [];
      if (res.created) parts.push(`${res.created} novo(s)`);
      if (res.reactivated) parts.push(`${res.reactivated} reativado(s)`);
      if (res.unchanged) parts.push(`${res.unchanged} já ativo(s)`);
      toast.success(`Vínculos atualizados: ${parts.join(", ") || "nada a fazer"}.`);
      setPicked(new Set());
      setConfirmOpen(false);
      qc.invalidateQueries({ queryKey: ["team-assigns"] });
    },
    onError: (e: Error) => {
      toast.error(e.message);
      setConfirmOpen(false);
    },
  });

  const removeMut = useMutation({
    mutationFn: (assignment_id: string) => removeFn({ data: { assignment_id } }),
    onSuccess: () => {
      toast.success("Vínculo inativado.");
      qc.invalidateQueries({ queryKey: ["team-assigns"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const reactivateMut = useMutation({
    mutationFn: (technician_id: string) =>
      addBatchFn({ data: { user_profile_id: selectedUserId, technician_ids: [technician_id] } }),
    onSuccess: () => {
      toast.success("Vínculo reativado.");
      qc.invalidateQueries({ queryKey: ["team-assigns"] });
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const selectedUser = selectedUserId ? usersById.get(selectedUserId) : undefined;

  const otherUserLabel = (techId: string): string | null => {
    const others = (activeAssignedUsersByTech.get(techId) ?? []).filter(
      (uid) => uid !== selectedUserId,
    );
    if (others.length === 0) return null;
    const names = others
      .map((uid) => usersById.get(uid))
      .map((u) => (u ? u.full_name || u.email : "outro usuário"));
    if (names.length === 1) return `Já vinculado a ${names[0]}`;
    return `Já vinculado a ${names[0]} +${names.length - 1}`;
  };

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
          <div className="max-h-[520px] overflow-y-auto rounded-md border">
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
                        onClick={() => onSelectUser(u.id)}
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

      <div className="lg:col-span-8 space-y-4">
        <Card>
          <CardHeader>
            <CardTitle>
              Técnicos vinculados
              {selectedUser ? ` — ${selectedUser.full_name || selectedUser.email}` : ""}
            </CardTitle>
            <CardDescription>
              {selectedUser
                ? "Remover apenas inativa o vínculo (mantém histórico)."
                : "Selecione um usuário à esquerda."}
            </CardDescription>
          </CardHeader>
          <CardContent>
            {!selectedUser ? (
              <p className="text-sm text-muted-foreground">Nenhum usuário selecionado.</p>
            ) : (
              <div className="rounded-md border">
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead>Técnico</TableHead>
                      <TableHead>Status</TableHead>
                      <TableHead className="w-[140px]">Ação</TableHead>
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
                                  disabled={reactivateMut.isPending}
                                  onClick={() => reactivateMut.mutate(a.technician_id)}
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
            )}
          </CardContent>
        </Card>

        {selectedUser ? (
          <Card>
            <CardHeader>
              <CardTitle>Adicionar técnicos</CardTitle>
              <CardDescription>
                Selecione um ou mais técnicos. Um técnico pode estar vinculado a
                mais de um usuário (cobertura).
              </CardDescription>
            </CardHeader>
            <CardContent className="space-y-3">
              <div className="flex flex-col gap-2 sm:flex-row sm:items-center sm:justify-between">
                <Input
                  placeholder="Filtrar técnico"
                  value={techFilter}
                  onChange={(e) => setTechFilter(e.target.value)}
                  className="sm:max-w-xs"
                />
                <div className="flex items-center gap-3">
                  <span className="text-xs text-muted-foreground">
                    {picked.size} selecionado(s)
                  </span>
                  <Button
                    size="sm"
                    disabled={picked.size === 0 || addBatchMut.isPending}
                    onClick={() => setConfirmOpen(true)}
                  >
                    Vincular selecionados
                  </Button>
                </div>
              </div>

              <div className="max-h-[420px] overflow-y-auto rounded-md border">
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead className="w-[44px]">
                        <Checkbox
                          checked={allVisibleChecked}
                          onCheckedChange={(c) => toggleAllVisible(Boolean(c))}
                          aria-label="Selecionar todos os visíveis"
                        />
                      </TableHead>
                      <TableHead>Técnico</TableHead>
                      <TableHead>Observação</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {availableTechs.length === 0 ? (
                      <TableRow>
                        <TableCell colSpan={3} className="text-sm text-muted-foreground">
                          Nenhum técnico disponível para adicionar.
                        </TableCell>
                      </TableRow>
                    ) : (
                      availableTechs.map((t) => {
                        const note = otherUserLabel(t.id);
                        const isPicked = picked.has(t.id);
                        return (
                          <TableRow
                            key={t.id}
                            className="cursor-pointer"
                            onClick={() => togglePick(t.id)}
                          >
                            <TableCell onClick={(e) => e.stopPropagation()}>
                              <Checkbox
                                checked={isPicked}
                                onCheckedChange={() => togglePick(t.id)}
                                aria-label={`Selecionar ${t.technician_name}`}
                              />
                            </TableCell>
                            <TableCell className="text-sm">{t.technician_name}</TableCell>
                            <TableCell>
                              {note ? (
                                <div className="flex flex-col gap-1">
                                  <Badge variant="outline" className="w-fit text-[11px]">
                                    {note}
                                  </Badge>
                                  {isPicked ? (
                                    <span className="text-[11px] text-muted-foreground">
                                      Também será vinculado a este usuário (cobertura).
                                    </span>
                                  ) : null}
                                </div>
                              ) : (
                                <span className="text-[11px] text-muted-foreground">—</span>
                              )}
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
        ) : null}
      </div>

      <AlertDialog open={confirmOpen} onOpenChange={setConfirmOpen}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>Confirmar vínculo em lote</AlertDialogTitle>
            <AlertDialogDescription>
              Vincular {picked.size} técnico(s) a{" "}
              <strong>{selectedUser?.full_name || selectedUser?.email}</strong>?
              Técnicos já vinculados a outros usuários permanecem vinculados a eles
              (cobertura). Vínculos já ativos para este usuário não serão duplicados.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={addBatchMut.isPending}>Cancelar</AlertDialogCancel>
            <AlertDialogAction
              disabled={addBatchMut.isPending}
              onClick={(e) => {
                e.preventDefault();
                addBatchMut.mutate(Array.from(picked));
              }}
            >
              Confirmar
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}
