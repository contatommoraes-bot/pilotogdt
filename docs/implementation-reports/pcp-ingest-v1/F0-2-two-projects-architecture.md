# F0.2 — Revisão arquitetural: dois projetos Supabase distintos

**Status:** somente planejamento. Nenhuma implementação autorizada. F1
continua bloqueada. Nenhum SQL, bucket, secret ou robô foi alterado.

## 1. Fato confirmado

- Projeto que hoje contém o bucket `relatorios` (destino atual do robô):
  `iaftmervxvhykkgclrff` (chamado adiante **PROJ-EXT**).
- Projeto Supabase vinculado ao GDT (onde vivem `raw_attendances`,
  `import_batches`, RPCs de importação e onde a Edge Function `ingest-pcp`
  será implantada em F3): `fipyeknmajdkihuowrpk` (chamado adiante
  **PROJ-GDT**).

São projetos distintos. A ausência anterior do bucket `relatorios` em
`storage.buckets` no PROJ-GDT está integralmente explicada — não foi erro
de consulta, cache ou permissão. O plano v2 foi escrito assumindo um
único projeto e precisa ser corrigido antes de F1.

## 2. Comparação das alternativas

Critérios: segurança, simplicidade, rollback, ausência de `service_role`
cruzada, impacto no robô, impacto em usuários atuais do PROJ-EXT.

### A. Migrar uploads futuros para o PROJ-GDT (corte único)

- **Segurança:** ótima — a Edge Function lê apenas o próprio projeto,
  nenhum credencial cruzado, `service_role` do PROJ-GDT permanece
  isolada nele.
- **Simplicidade final:** ótima — restam um único bucket, um único fluxo.
- **Simplicidade de transição:** ruim — corte "big bang" no robô. Qualquer
  problema em F1–F3 exige rollback imediato do robô, o que reintroduz
  janela sem publicação.
- **Rollback:** exige alteração do robô nas duas direções.
- **Homologação em paralelo:** impossível. O robô publica em um só lugar.
- **Consumidores atuais do PROJ-EXT:** perdem novos arquivos assim que o
  corte acontece; arquivos antigos permanecem lá, mas parados.

### B. Dupla publicação temporária (recomendada — aditiva)

- Robô continua publicando em PROJ-EXT (como hoje) **e** passa a publicar
  também em PROJ-GDT, em um bucket `relatorios` novo, privado desde a
  criação.
- A Edge Function `ingest-pcp` (em PROJ-GDT) consome **apenas** a cópia
  local em PROJ-GDT. Nunca acessa PROJ-EXT.
- Nenhuma credencial de PROJ-GDT vai para PROJ-EXT e vice-versa.
- Homologação acontece com fluxo de produção intacto: se F1–F3 der
  errado, basta desligar o consumo local; PROJ-EXT segue recebendo
  normalmente.
- **Segurança:** ótima — sem `service_role` cruzada, sem URL assinada
  cruzada, cada projeto trata seu próprio Storage.
- **Simplicidade:** média durante a transição (dois destinos), mas cada
  destino isolado e conhecido.
- **Rollback:** ótimo — remover o segundo upload devolve o sistema ao
  estado atual sem efeito colateral.
- **Custo do robô:** um segundo upload por publicação, mesmo payload,
  chave separada.
- **Trade-off explícito:** duplica temporariamente o custo de Storage e a
  superfície de falha do robô (dois destinos podem divergir — tratado no
  §11).

### C. Edge Function do GDT baixa do PROJ-EXT via URL assinada

- Robô continua publicando em PROJ-EXT e passa a fornecer, junto do
  manifest, uma URL assinada (`createSignedUrl`) daquele objeto. A Edge
  Function em PROJ-GDT baixa o arquivo por HTTP.
- **Segurança:** aceitável, **mas** exige que o robô tenha permissão de
  gerar URL assinada no PROJ-EXT (já tem, hoje é upload). A URL vaza
  temporariamente o conteúdo para quem interceptar o manifest até
  expirar. Precisa de expiração curta (<5 min) e HTTPS obrigatório —
  já garantido pelo Supabase, mas a URL passa por logs, tracing e
  memória de terceiros.
- **Simplicidade:** aparente. Introduz dependência de rede cruzada:
  falha em PROJ-EXT (indisponibilidade, cota, rotação de chave) quebra
  ingestão no PROJ-GDT sem que este tenha controle.
- **Rollback:** aceitável, mas exige mudança no robô e na Edge Function
  simultaneamente.
- **Acoplamento operacional:** dois projetos passam a compartilhar o
  caminho crítico de produção do GDT. Pior isolamento de todos.

### D. Credenciais cruzadas (`service_role` de um projeto no outro)

- Descartada por política. Guarda-se aqui apenas para registro.
- **Segurança:** inaceitável. Uma `service_role` cruzada expõe todas as
  tabelas do projeto alheio (bypass de RLS) para quem opera o projeto
  local. Não existe forma de restringir uma `service_role` a "apenas
  Storage de um bucket" — ela é global ao projeto.
- **Simplicidade:** ilusória. **Rollback:** exige rotação de chave.
- **Recomendação:** não usar em hipótese alguma.

## 3. Recomendação preliminar

Alternativa **B (dupla publicação temporária)**. Ela é a única aditiva,
mantém isolamento total dos dois `service_role`, permite homologar F1–F3
sem risco ao fluxo atual do PROJ-EXT e tem rollback trivial (remover o
segundo upload). O custo é uma pequena duplicação temporária de Storage
e um upload extra por publicação, ambos aceitáveis durante a janela de
homologação.

## 4. Plano revisado para o cenário B

Todo o texto abaixo é **planejamento**. Nada é criado, aplicado ou
configurado agora.

### 4.1. Criação futura do bucket `relatorios` no PROJ-GDT (F7, não F1)

- Bucket: `relatorios`, projeto PROJ-GDT.
- **Privado desde a criação.** Nunca ligar `public = true` em ambiente
  algum. A Edge Function acessa via `service_role` do PROJ-GDT
  exclusivamente dentro da própria função.
- Layout de path interno idêntico ao contrato do plano v2:
  `pcp/YYYY-MM-DD/dados_pcp.xlsx` (e `dados_pcp_latest.json` quando
  aplicável). Isso preserva o parser, o adaptador Connect e a validação
  de path já provados em F0.
- Sem migração dos objetos antigos do PROJ-EXT — arquivos antigos ficam
  onde estão. Somente uploads a partir de F1 chegarão ao PROJ-GDT.

### 4.2. Políticas mínimas de acesso

- Nenhuma policy `TO anon`. Nenhuma policy `TO authenticated` de leitura
  no bucket `relatorios`.
- O robô GitHub Actions envia via uma chave dedicada de Storage (§4.4).
  A Edge Function `ingest-pcp` lê via `service_role` do PROJ-GDT, que
  bypassa RLS por construção — não é necessária policy para essa leitura.
- Sem `getPublicUrl`. Sem `createSignedUrl` durante ingestão. Sem
  exposição do objeto para o cliente do GDT.

### 4.3. Autenticação do segundo upload pelo GitHub

- O robô já possui uma chave para o PROJ-EXT (a `SUPABASE_KEY` atual —
  ver §4.4 sobre classificação).
- Para o PROJ-GDT, uma **segunda chave**, separada, específica do
  PROJ-GDT, injetada como novo secret do repositório do robô. Sem reuso,
  sem "chave universal".
- O workflow do robô é alterado apenas em F5 (não autorizada agora)
  para: gerar o arquivo → subir em PROJ-EXT (comportamento atual) →
  subir em PROJ-GDT (novo passo aditivo) → chamar a Edge Function do
  PROJ-GDT.

### 4.4. Classificação da `SUPABASE_KEY` atual (sem revelar valor)

- A chave hoje configurada no robô pertence ao PROJ-EXT. Não é possível
  usá-la contra o PROJ-GDT — chaves Supabase são vinculadas ao projeto
  de origem.
- Classificação por comportamento observável: ela precisa **escrever** em
  `storage.objects` do PROJ-EXT. Chaves `anon` não podem fazer isso
  contra bucket privado sem policy `TO anon` de INSERT (que não deveria
  existir). Portanto, a chave atual é operacionalmente equivalente a uma
  chave privilegiada de escrita — na prática hoje, `service_role` do
  PROJ-EXT, ou uma chave nova formato `sb_secret_*` do PROJ-EXT. O
  valor exato não é lido nem exibido; a classificação é feita a partir
  da capacidade requerida, não do conteúdo.
- **Implicação:** a chave atual **não** deve ser copiada para uso contra
  PROJ-GDT. Ela também não deve ganhar novos escopos; ela permanece
  restrita ao PROJ-EXT.

### 4.5. Necessidade de uma segunda chave

- **Sim.** Uma nova credencial, gerada dentro do PROJ-GDT, escopada ao
  que for necessário para o upload em `relatorios/pcp/…`.
- Ordem de preferência de tipo (a validar em F5, quando autorizada):
  1. Chave de acesso ao Storage do PROJ-GDT com escopo mínimo (upload
     no bucket `relatorios`, sem SELECT em outras tabelas, sem
     capacidade de admin de Auth).
  2. Somente se (1) não estiver disponível na modalidade escopada, uma
     `service_role` do PROJ-GDT usada estritamente para o upload,
     jamais exposta ao runtime do GDT.
- A chave é armazenada como **secret do repositório do robô**, distinta
  da chave do PROJ-EXT. Nunca colocada em `.env` do GDT, nem em
  variáveis do Cloud Function do PROJ-GDT, nem lida por qualquer
  código do app GDT.

### 4.6. Possibilidade de chave limitada só a Storage

- Sim, desde que o modelo de chaves de acesso Supabase disponível ao
  operador do PROJ-GDT permita gerar um token com escopo restrito a
  Storage (bucket `relatorios`, verbo INSERT/upload). Isso é preferível
  a uma `service_role`. Se indisponível, adota-se `service_role` do
  PROJ-GDT confinada ao passo de upload do robô. A confirmação técnica
  desse escopo é parte de F5, não deste documento.

### 4.7. Ordem dos uploads

Ordem proposta em cada execução do robô, durante a janela B:

1. Gerar `dados_pcp.xlsx` localmente. Calcular SHA-256 uma única vez
   sobre esse buffer.
2. Upload no **PROJ-EXT** (destino atual — mantém sistemas legados
   funcionando).
3. Upload no **PROJ-GDT** (destino novo — necessário para F1 acionar
   a Edge Function).
4. Publicar `dados_pcp_latest.json` (manifest) em PROJ-EXT.
5. Publicar `dados_pcp_latest.json` (manifest) em PROJ-GDT.
6. Chamar a Edge Function do PROJ-GDT com o manifest canônico + HMAC.

Justificativa: PROJ-EXT primeiro preserva o comportamento atual mesmo se
o passo em PROJ-GDT falhar. O acionamento da Edge Function é o último
passo, para garantir que ele só ocorra depois de o binário estar
efetivamente disponível no projeto que a função lê.

### 4.8. Comportamento se um projeto aceitar e o outro falhar

Quatro cenários, com decisão explícita em cada:

| # | PROJ-EXT | PROJ-GDT | Ação do robô | Consequência |
|---|----------|----------|--------------|--------------|
| 1 | ok | ok | seguir para (4.7-6) | fluxo normal, F1 acionada |
| 2 | ok | falha | **não** chamar Edge Function; registrar falha; **abortar sem retry destrutivo**; alertar operador | PROJ-EXT permanece consistente; PROJ-GDT sem novo arquivo → Edge Function não é acionada, ingestão fica parada até nova rodada |
| 3 | falha | ok | **não** chamar Edge Function; deletar o objeto recém-criado em PROJ-GDT (compensação) ou marcá-lo como órfão; alertar operador | evita divergência: se PROJ-EXT não tem o arquivo, PROJ-GDT também não deve ter |
| 4 | falha | falha | abortar; alertar; nada é acionado | estado inalterado |

Em todos os casos, **quem controla o acionamento da Edge Function é o
upload em PROJ-GDT**, não o em PROJ-EXT. Isso é intencional: garante que
a Edge Function nunca é chamada para um arquivo que ela não consegue
baixar. O upload em PROJ-EXT é preservado por continuidade, não por ser
gatilho.

### 4.9. Qual publicação controla o acionamento da Edge Function

Apenas a publicação bem-sucedida no **PROJ-GDT**. A Edge Function
`ingest-pcp`, quando implantada em F3, receberá o manifest do robô
contendo `storage_path = "relatorios/pcp/YYYY-MM-DD/…"` referente ao
PROJ-GDT, validará HMAC, e baixará **somente** de seu próprio Storage.
Ela nunca consulta PROJ-EXT.

### 4.10. Rollback

Três níveis de rollback, independentes:

1. **Desligar consumo (rollback rápido, sem alterar o robô):** em F3,
   desabilitar a Edge Function `ingest-pcp` no PROJ-GDT. O robô continua
   fazendo os dois uploads; nada é ingerido; PROJ-EXT segue como hoje.
2. **Desligar o segundo upload (rollback do escopo B):** alterar o
   workflow do robô em F5 para remover os passos de PROJ-GDT. O sistema
   volta exatamente ao estado atual (pré-F1). Nenhum efeito colateral
   sobre PROJ-EXT.
3. **Descartar o bucket local:** em PROJ-GDT, esvaziar o bucket
   `relatorios` e removê-lo. Reversível, não há dependência do app GDT
   sobre esse bucket até F3 (§6 de F0-edge-security-current-state
   confirma que nenhum consumidor no cliente lê `relatorios`).

Nenhum desses rollbacks precisa tocar o PROJ-EXT.

### 4.11. Validar que os dois arquivos têm o mesmo SHA-256

Regra: o SHA-256 é calculado **uma vez**, sobre o buffer em memória do
robô, antes de qualquer upload. Esse valor é o mesmo enviado nos dois
manifests.

Validação em três camadas, planejada para F5/F1:

1. **Robô (cliente):** após cada upload, um `HEAD`/`stat` no objeto
   confirma tamanho igual ao buffer local. Divergência aborta antes de
   acionar a Edge Function.
2. **Manifest → Edge Function:** o manifest carrega o SHA-256 canônico.
   A Edge Function, ao baixar o objeto do PROJ-GDT, recalcula o SHA-256
   sobre os bytes recebidos e compara. Divergência → resposta
   `409 hash_mismatch` (já prevista no contrato do rascunho em
   `docs/drafts/ingest-pcp/index.ts`).
3. **Auditoria periódica (fora do caminho quente):** um job manual (não
   automático) pode, opcionalmente, comparar por data a soma dos objetos
   dos dois projetos usando `HEAD` — sem baixar conteúdo — para detectar
   drift silencioso. Esse job só é implementado se necessário; não
   bloqueia F1.

O SHA-256 nunca é recalculado independentemente em cada projeto pelo
robô; é sempre o mesmo valor de origem propagado. Isso garante que
"idênticos" significa "vieram do mesmo buffer".

### 4.12. Quando o projeto antigo poderá parar de receber arquivos

Critérios cumulativos para encerrar a dupla publicação (fim da janela B):

1. F1–F3 aplicadas, homologadas em produção e estáveis por um período
   observável definido em F8 (a definir com o operador — sugestão
   preliminar: N execuções consecutivas sem falha, ou D dias corridos,
   o que for mais restritivo).
2. Confirmação com os consumidores atuais do PROJ-EXT (fora do escopo
   do GDT) de que eles não dependem mais de novos arquivos naquele
   bucket — se dependem, o desligamento é bloqueado até que migrem.
3. Aprovação explícita do operador do robô e do responsável pelo
   PROJ-EXT.

Só após (1)+(2)+(3): o passo de upload em PROJ-EXT é removido do
workflow do robô em uma fatia posterior (não é F5). Os arquivos
históricos em PROJ-EXT permanecem lá até decisão separada de retenção;
esta revisão não propõe apagá-los.

## 5. O que este documento **não** faz

- Não cria bucket em nenhum projeto.
- Não aplica SQL em nenhum projeto.
- Não altera secrets em nenhum projeto.
- Não altera o robô.
- Não inicia F1.
- Não lê nem exibe o valor de nenhuma credencial.
- Não acessa o PROJ-EXT.

## 6. Encerramento

**Recomendação:** alternativa **B — dupla publicação temporária**.

**F0.1 continua pendente** (equivalência com o importador manual atual +
fixture real sanitizada).

**F1 continua não autorizada.** A execução de F1 depende, além de F0.1,
da confirmação escrita de qual alternativa (A/B/C) será adotada.

**Nenhuma fase posterior iniciada.** Aguardando revisão e autorização
explícita.
