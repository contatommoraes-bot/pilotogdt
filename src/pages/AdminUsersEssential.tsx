import { useMemo, useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";

import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { Badge } from "@/components/ui/badge";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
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
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

import {
  ASSIGNABLE_ROLES,
  ROLE_LABELS,
  changeUserRole,
  disableUser,
  listEssentialUsers,
  reactivateUser,
  type AssignableRole,
  type EssentialUserRow,
  type MutationResult,
} from "@/lib/api/admin-essential-users.functions";

import {
  assignTechniciansBatch,
  listTeamTechnicians,
  unassignTechnician,
  type TeamTechnician,
} from "@/lib/api/team-management.functions";

type PendingAction =
  | { kind: "role"; user: EssentialUserRow; new_role: AssignableRole }
  | { kind: "disable"; user: EssentialUserRow }
  | { kind: "reactivate"; user: EssentialUserRow };

export default function AdminUsersEssentialPage() {
  const navigate = useNavigate();
  const { data: me, isLoading: meLoading } = useCurrentProfile();
  const isAdmin = me?.role === "admin" && me?.status === "active";

  if (!meLoading && !isAdmin) {
    navigate({ to: "/routes" });
    return (
      <div className="flex min-h-screen items-center justify-center text-sm text-muted-foreground">
        Acesso não autorizado.
      </div>
    );
  }

  return (
    <AppShell>
      <main className="container mx-auto px-6 py-8 space-y-6">
        <header>
          <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
            Administração
          </p>
          <h1 className="mt-1 text-[24px] font-semibold leading-8 text-foreground">
            Admin / Usuários — Essencial v1
          </h1>
          <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
            Alteração de perfil, desativação/reativação e vínculo de técnicos.
            Convites e reset de senha permanecem na tela &quot;Gestão de Usuários&quot;.
          </p>
        </header>
        <EssentialUsersCard />
      </main>
    </AppShell>
  );
}

function statusLabel(s: EssentialUserRow["status"]) {
  return s === "active" ? "Ativo" : s === "disabled" ? "Desativado" : "Pendente";
}

function statusVariant(s: EssentialUserRow["status"]): "default" | "secondary" | "destructive" {
  if (s === "active") return "default";
  if (s === "disabled") return "destructive";
  return "secondary";
}

function EssentialUsersCard() {
  const qc = useQueryClient();
  const list = useServerFn(listEssentialUsers);
  const listTechs = useServerFn(listTeamTechnicians);

  const [search, setSearch] = useState("");
  const [filterRole, setFilterRole] = useState<"all" | AssignableRole | "legacy">("all");
  const [filterStatus, setFilterStatus] =
    useState<"all" | EssentialUserRow["status"]>("all");
  const [assignFor, setAssignFor] = useState<EssentialUserRow | null>(null);
  const [pending, setPending] = useState<PendingAction | null>(null);

  const usersQuery = useQuery({
    queryKey: ["admin-essential-users"],
    queryFn: () => list(),
    refetchOnMount: "always",
  });

  const techQuery = useQuery<TeamTechnician[]>({
    queryKey: ["admin-essential-technicians"],
    queryFn: () => listTechs(),
    staleTime: 60_000,
  });

  const filtered = useMemo(() => {
    const rows = usersQuery.data ?? [];
    const q = search.trim().toLowerCase();
    return rows.filter((u) => {
      if (filterStatus !== "all" && u.status !== filterStatus) return false;
      if (filterRole === "legacy" && !u.role_is_legacy) return false;
      if (filterRole !== "all" && filterRole !== "legacy" && u.role !== filterRole)
        return false;
      if (q) {
        const hay = `${u.full_name ?? ""} ${u.email}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }, [usersQuery.data, search, filterRole, filterStatus]);

  const invalidate = () => {
    qc.invalidateQueries({ queryKey: ["admin-essential-users"] });
  };

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle>Usuários cadastrados</CardTitle>
          <CardDescription>
            Autoridade temporária: <code>user_profiles.role</code> /{" "}
            <code>user_profiles.status</code>. Roles legadas
            (&quot;supervisor&quot;, &quot;consulta&quot;) são exibidas apenas para
            leitura.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <div className="grid gap-3 md:grid-cols-4">
            <div className="space-y-1 md:col-span-2">
              <Label>Buscar</Label>
              <Input
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Nome ou e-mail"
              />
            </div>
            <div className="space-y-1">
              <Label>Perfil</Label>
              <Select
                value={filterRole}
                onValueChange={(v) => setFilterRole(v as typeof filterRole)}
              >
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="all">Todos</SelectItem>
                  {ASSIGNABLE_ROLES.map((r) => (
                    <SelectItem key={r} value={r}>
                      {ROLE_LABELS[r]}
                    </SelectItem>
                  ))}
                  <SelectItem value="legacy">Somente legados</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <div className="space-y-1">
              <Label>Status</Label>
              <Select
                value={filterStatus}
                onValueChange={(v) => setFilterStatus(v as typeof filterStatus)}
              >
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="all">Todos</SelectItem>
                  <SelectItem value="active">Ativo</SelectItem>
                  <SelectItem value="pending">Pendente</SelectItem>
                  <SelectItem value="disabled">Desativado</SelectItem>
                </SelectContent>
              </Select>
            </div>
          </div>

          {usersQuery.isLoading ? (
            <p className="text-sm text-muted-foreground">Carregando...</p>
          ) : usersQuery.isError ? (
            <p className="text-sm text-destructive">
              {(usersQuery.error as Error)?.message ?? "Erro ao carregar."}
            </p>
          ) : (
            <div className="overflow-x-auto">
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>Nome</TableHead>
                    <TableHead>E-mail</TableHead>
                    <TableHead>Perfil</TableHead>
                    <TableHead>Status</TableHead>
                    <TableHead>Criado em</TableHead>
                    <TableHead>Técnicos</TableHead>
                    <TableHead className="text-right">Ações</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {filtered.map((u) => (
                    <UserRow
                      key={u.profile_id}
                      user={u}
                      onChangeRole={(new_role) =>
                        setPending({ kind: "role", user: u, new_role })
                      }
                      onDisable={() => setPending({ kind: "disable", user: u })}
                      onReactivate={() =>
                        setPending({ kind: "reactivate", user: u })
                      }
                      onManageTechnicians={() => setAssignFor(u)}
                    />
                  ))}
                  {filtered.length === 0 ? (
                    <TableRow>
                      <TableCell
                        colSpan={7}
                        className="py-8 text-center text-sm text-muted-foreground"
                      >
                        Nenhum usuário encontrado.
                      </TableCell>
                    </TableRow>
                  ) : null}
                </TableBody>
              </Table>
            </div>
          )}
        </CardContent>
      </Card>

      <ReasonDialog
        pending={pending}
        onClose={() => setPending(null)}
        onDone={invalidate}
      />

      <AssignTechniciansDialog
        user={assignFor}
        allTechnicians={techQuery.data ?? []}
        onClose={() => setAssignFor(null)}
        onDone={invalidate}
      />
    </>
  );
}

function UserRow({
  user,
  onChangeRole,
  onDisable,
  onReactivate,
  onManageTechnicians,
}: {
  user: EssentialUserRow;
  onChangeRole: (r: AssignableRole) => void;
  onDisable: () => void;
  onReactivate: () => void;
  onManageTechnicians: () => void;
}) {
  const created = new Date(user.created_at).toLocaleDateString("pt-BR");
  return (
    <TableRow>
      <TableCell className="font-medium">{user.full_name ?? "—"}</TableCell>
      <TableCell className="text-sm">{user.email}</TableCell>
      <TableCell className="space-x-2">
        {user.role_is_legacy ? (
          <>
            <span>{ROLE_LABELS[user.role]}</span>
            <Badge variant="outline" className="text-[10px]">
              Legado
            </Badge>
          </>
        ) : (
          <Select
            value={user.role}
            onValueChange={(v) => onChangeRole(v as AssignableRole)}
          >
            <SelectTrigger className="h-8 w-[160px]">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              {ASSIGNABLE_ROLES.map((r) => (
                <SelectItem key={r} value={r}>
                  {ROLE_LABELS[r]}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
        )}
      </TableCell>
      <TableCell>
        <Badge variant={statusVariant(user.status)}>{statusLabel(user.status)}</Badge>
      </TableCell>
      <TableCell className="text-sm text-muted-foreground">{created}</TableCell>
      <TableCell className="text-sm">
        {user.technicians.length === 0 ? (
          <span className="text-muted-foreground">—</span>
        ) : (
          <span title={user.technicians.map((t) => t.technician_name).join(", ")}>
            {user.technicians.length} vinculado
            {user.technicians.length > 1 ? "s" : ""}
          </span>
        )}
      </TableCell>
      <TableCell className="text-right space-x-2 whitespace-nowrap">
        <Button size="sm" variant="outline" onClick={onManageTechnicians}>
          Técnicos
        </Button>
        {user.status === "disabled" ? (
          <Button size="sm" onClick={onReactivate}>
            Reativar
          </Button>
        ) : (
          <Button size="sm" variant="destructive" onClick={onDisable}>
            Desativar
          </Button>
        )}
      </TableCell>
    </TableRow>
  );
}

function ReasonDialog({
  pending,
  onClose,
  onDone,
}: {
  pending: PendingAction | null;
  onClose: () => void;
  onDone: () => void;
}) {
  const changeRole = useServerFn(changeUserRole);
  const disable = useServerFn(disableUser);
  const reactivate = useServerFn(reactivateUser);
  const [reason, setReason] = useState("");

  const mut = useMutation({
    mutationFn: async () => {
      if (!pending) return { ok: true, noop: true } satisfies MutationResult;
      if (pending.kind === "role") {
        return await changeRole({
          data: {
            target_profile_id: pending.user.profile_id,
            new_role: pending.new_role,
            reason,
          },
        });
      }
      if (pending.kind === "disable") {
        return await disable({
          data: { target_profile_id: pending.user.profile_id, reason },
        });
      }
      return await reactivate({
        data: { target_profile_id: pending.user.profile_id, reason },
      });
    },
    onSuccess: (res) => {
      if (res?.noop) {
        toast.info("Nenhuma alteração aplicada (estado já esperado).");
      } else {
        toast.success("Operação concluída.");
      }
      setReason("");
      onDone();
      onClose();
    },
    onError: (e: Error) =>
      toast.error(e.message ?? "Falha ao executar operação.", {
        duration: 10000,
      }),
  });

  const open = pending !== null;
  const title =
    pending?.kind === "role"
      ? `Alterar perfil para ${ROLE_LABELS[pending.new_role]}`
      : pending?.kind === "disable"
        ? "Desativar usuário"
        : "Reativar usuário";
  const target = pending?.user;

  return (
    <Dialog
      open={open}
      onOpenChange={(v) => {
        if (!v) {
          setReason("");
          onClose();
        }
      }}
    >
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{title}</DialogTitle>
          <DialogDescription>
            {target
              ? `${target.full_name ?? target.email} — ${target.email}`
              : ""}
          </DialogDescription>
        </DialogHeader>
        <div className="space-y-2">
          <Label htmlFor="reason">Motivo (obrigatório, 3–500 caracteres)</Label>
          <Textarea
            id="reason"
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            maxLength={500}
            rows={4}
            placeholder="Descreva o motivo da operação para fins de auditoria."
          />
        </div>
        <DialogFooter>
          <Button
            variant="outline"
            onClick={() => {
              setReason("");
              onClose();
            }}
          >
            Cancelar
          </Button>
          <Button
            onClick={() => mut.mutate()}
            disabled={mut.isPending || reason.trim().length < 3}
          >
            {mut.isPending ? "Executando..." : "Confirmar"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

function AssignTechniciansDialog({
  user,
  allTechnicians,
  onClose,
  onDone,
}: {
  user: EssentialUserRow | null;
  allTechnicians: TeamTechnician[];
  onClose: () => void;
  onDone: () => void;
}) {
  const batch = useServerFn(assignTechniciansBatch);
  const unassign = useServerFn(unassignTechnician);
  const [selectedTechId, setSelectedTechId] = useState<string>("");

  const assignMut = useMutation({
    mutationFn: async () => {
      if (!user || !selectedTechId) return;
      return await batch({
        data: {
          user_profile_id: user.profile_id,
          technician_ids: [selectedTechId],
        },
      });
    },
    onSuccess: () => {
      toast.success("Técnico vinculado.");
      setSelectedTechId("");
      onDone();
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const unassignMut = useMutation({
    mutationFn: async (assignment_id: string) => {
      return await unassign({ data: { assignment_id } });
    },
    onSuccess: () => {
      toast.success("Técnico desvinculado.");
      onDone();
    },
    onError: (e: Error) => toast.error(e.message),
  });

  const alreadyLinkedIds = new Set(user?.technicians.map((t) => t.technician_id));
  const available = allTechnicians.filter((t) => !alreadyLinkedIds.has(t.id));

  return (
    <Dialog open={user !== null} onOpenChange={(v) => !v && onClose()}>
      <DialogContent className="max-w-lg">
        <DialogHeader>
          <DialogTitle>Vínculos de técnicos</DialogTitle>
          <DialogDescription>
            {user ? `${user.full_name ?? user.email} — ${user.email}` : ""}
          </DialogDescription>
        </DialogHeader>

        <div className="space-y-3">
          <div>
            <Label className="text-xs uppercase text-muted-foreground">
              Vinculados ({user?.technicians.length ?? 0})
            </Label>
            {user && user.technicians.length > 0 ? (
              <ul className="mt-2 divide-y rounded border">
                {user.technicians.map((t) => (
                  <li
                    key={t.assignment_id}
                    className="flex items-center justify-between px-3 py-2 text-sm"
                  >
                    <span>{t.technician_name}</span>
                    <Button
                      size="sm"
                      variant="ghost"
                      disabled={unassignMut.isPending}
                      onClick={() => unassignMut.mutate(t.assignment_id)}
                    >
                      Desvincular
                    </Button>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="mt-2 text-sm text-muted-foreground">
                Nenhum técnico vinculado.
              </p>
            )}
          </div>

          <div className="space-y-1">
            <Label>Adicionar vínculo</Label>
            <div className="flex gap-2">
              <Select value={selectedTechId} onValueChange={setSelectedTechId}>
                <SelectTrigger>
                  <SelectValue placeholder="Selecione um técnico..." />
                </SelectTrigger>
                <SelectContent>
                  {available.map((t) => (
                    <SelectItem key={t.id} value={t.id}>
                      {t.technician_name}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
              <Button
                onClick={() => assignMut.mutate()}
                disabled={!selectedTechId || assignMut.isPending}
              >
                {assignMut.isPending ? "..." : "Vincular"}
              </Button>
            </div>
          </div>
        </div>

        <DialogFooter>
          <Button variant="outline" onClick={onClose}>
            Fechar
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
