/**
 * Contrato interno do pipeline de importação (fonte-agnóstico).
 *
 * Qualquer adaptador (Connect, upload manual, API futura) deve produzir
 * linhas neste formato para que o pipeline grave nas tabelas atuais sem
 * conhecer a origem dos dados.
 *
 * IMPORTANTE: A forma de `NormalizedAttendance` reproduz exatamente a
 * estrutura `Prepared` usada pelo importador Connect original. Não altere
 * campos sem revisar o pipeline e o hash de deduplicação.
 */
export type NormalizedAttendance = {
  registration_date: string;
  technician_name_original: string;
  normalized_technician: string;
  work_order: string | null;
  service_order: string;
  contract_number: string | null;
  cod: string;
  destination_address: string;
  normalized_address: string;
  numero: string | null;
  complemento: string | null;
  bairro: string | null;
  cidade: string | null;
  uf: string;
  cep: string | null;
  start_time: string | null;
  end_time: string | null;
  attendance_hash: string;
  street_name: string | null;
  number_raw: string | null;
  house_number: string | null;
  neighborhood: string | null;
  full_geocode_address: string | null;
  /**
   * Metadado opcional: Tipo OS bruto vindo do Connect (normalizado
   * upper/trim/strip acentos). NÃO participa do attendance_hash nem
   * da deduplicação. `NULL` quando ausente do arquivo importado.
   */
  tipo_os_raw: string | null;
};

/**
 * Resultado do estágio de adaptação (parse + normalização + hash).
 * O pipeline consome esta estrutura para completar contadores no relatório.
 */
export type AdapterResult = {
  totalRows: number;
  prepared: NormalizedAttendance[];
  invalidCodDiscarded: number;
  invalidRowsDiscarded: number;
  warnings: string[];
};

export type ImportReport = {
  totalRows: number;
  imported: number;
  duplicatesIgnored: number;
  invalidCodDiscarded: number;
  invalidRowsDiscarded: number;
  techniciansCreated: number;
  techniciansCreatedNames: string[];
  durationMs: number;
  warnings: string[];
};
