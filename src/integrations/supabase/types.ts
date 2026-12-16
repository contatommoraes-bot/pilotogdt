export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "14.5"
  }
  public: {
    Tables: {
      address_corrections: {
        Row: {
          address_id: string
          corrected_by: string | null
          correction_reason: string | null
          created_at: string | null
          id: string
          new_latitude: number | null
          new_longitude: number | null
          old_latitude: number | null
          old_longitude: number | null
        }
        ComputedFields: never
        Insert: {
          address_id: string
          corrected_by?: string | null
          correction_reason?: string | null
          created_at?: string | null
          id?: string
          new_latitude?: number | null
          new_longitude?: number | null
          old_latitude?: number | null
          old_longitude?: number | null
        }
        Update: {
          address_id?: string
          corrected_by?: string | null
          correction_reason?: string | null
          created_at?: string | null
          id?: string
          new_latitude?: number | null
          new_longitude?: number | null
          old_latitude?: number | null
          old_longitude?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "address_corrections_address_id_fkey"
            columns: ["address_id"]
            isOneToOne: false
            referencedRelation: "addresses"
            referencedColumns: ["id"]
          },
        ]
      }
      addresses: {
        Row: {
          audit_query: string | null
          city: string | null
          created_at: string
          full_address: string
          full_geocode_address: string | null
          geocode_status: Database["public"]["Enums"]["geocode_status_enum"]
          geocoding_city: string | null
          geocoding_details: Json | null
          geocoding_query: string | null
          geocoding_status: string | null
          house_number: string | null
          id: string
          last_attempt_at: string | null
          last_error: string | null
          last_geocoded_at: string | null
          lat: number | null
          latitude: number | null
          lng: number | null
          longitude: number | null
          manual_correction: boolean | null
          neighborhood: string | null
          nominatim_city: string | null
          nominatim_suburb: string | null
          normalized_address: string
          original_address: string | null
          postal_code: string | null
          retry_count: number | null
          state: string | null
          street_name: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          audit_query?: string | null
          city?: string | null
          created_at?: string
          full_address: string
          full_geocode_address?: string | null
          geocode_status?: Database["public"]["Enums"]["geocode_status_enum"]
          geocoding_city?: string | null
          geocoding_details?: Json | null
          geocoding_query?: string | null
          geocoding_status?: string | null
          house_number?: string | null
          id?: string
          last_attempt_at?: string | null
          last_error?: string | null
          last_geocoded_at?: string | null
          lat?: number | null
          latitude?: number | null
          lng?: number | null
          longitude?: number | null
          manual_correction?: boolean | null
          neighborhood?: string | null
          nominatim_city?: string | null
          nominatim_suburb?: string | null
          normalized_address: string
          original_address?: string | null
          postal_code?: string | null
          retry_count?: number | null
          state?: string | null
          street_name?: string | null
          updated_at?: string
        }
        Update: {
          audit_query?: string | null
          city?: string | null
          created_at?: string
          full_address?: string
          full_geocode_address?: string | null
          geocode_status?: Database["public"]["Enums"]["geocode_status_enum"]
          geocoding_city?: string | null
          geocoding_details?: Json | null
          geocoding_query?: string | null
          geocoding_status?: string | null
          house_number?: string | null
          id?: string
          last_attempt_at?: string | null
          last_error?: string | null
          last_geocoded_at?: string | null
          lat?: number | null
          latitude?: number | null
          lng?: number | null
          longitude?: number | null
          manual_correction?: boolean | null
          neighborhood?: string | null
          nominatim_city?: string | null
          nominatim_suburb?: string | null
          normalized_address?: string
          original_address?: string | null
          postal_code?: string | null
          retry_count?: number | null
          state?: string | null
          street_name?: string | null
          updated_at?: string
        }
        Relationships: []
      }
      data_sources: {
        Row: {
          active: boolean
          code: string
          created_at: string
          description: string | null
          id: string
          name: string
          type: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          active?: boolean
          code: string
          created_at?: string
          description?: string | null
          id?: string
          name: string
          type: string
          updated_at?: string
        }
        Update: {
          active?: boolean
          code?: string
          created_at?: string
          description?: string | null
          id?: string
          name?: string
          type?: string
          updated_at?: string
        }
        Relationships: []
      }
      downtime_codes: {
        Row: {
          active: boolean
          classification: string
          code: string
          created_at: string
          description: string
          id: string
          is_expurgo: boolean
          notes: string | null
          requires_cop_validation: boolean
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          active?: boolean
          classification?: string
          code: string
          created_at?: string
          description: string
          id?: string
          is_expurgo?: boolean
          notes?: string | null
          requires_cop_validation?: boolean
          updated_at?: string
        }
        Update: {
          active?: boolean
          classification?: string
          code?: string
          created_at?: string
          description?: string
          id?: string
          is_expurgo?: boolean
          notes?: string | null
          requires_cop_validation?: boolean
          updated_at?: string
        }
        Relationships: []
      }
      import_batches: {
        Row: {
          created_at: string
          data_source_id: string
          duplicates_ignored: number
          duration_ms: number | null
          error_message: string | null
          file_hash: string | null
          file_name: string | null
          finished_at: string | null
          id: string
          imported_by: string | null
          imported_rows: number
          invalid_cod_discarded: number
          invalid_rows_discarded: number
          layout_version: string | null
          origin: string
          started_at: string
          status: string
          technicians_created: number
          total_rows: number
          updated_at: string
          warnings: NonNullable<Json>
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          data_source_id: string
          duplicates_ignored?: number
          duration_ms?: number | null
          error_message?: string | null
          file_hash?: string | null
          file_name?: string | null
          finished_at?: string | null
          id?: string
          imported_by?: string | null
          imported_rows?: number
          invalid_cod_discarded?: number
          invalid_rows_discarded?: number
          layout_version?: string | null
          origin?: string
          started_at?: string
          status?: string
          technicians_created?: number
          total_rows?: number
          updated_at?: string
          warnings?: NonNullable<Json>
        }
        Update: {
          created_at?: string
          data_source_id?: string
          duplicates_ignored?: number
          duration_ms?: number | null
          error_message?: string | null
          file_hash?: string | null
          file_name?: string | null
          finished_at?: string | null
          id?: string
          imported_by?: string | null
          imported_rows?: number
          invalid_cod_discarded?: number
          invalid_rows_discarded?: number
          layout_version?: string | null
          origin?: string
          started_at?: string
          status?: string
          technicians_created?: number
          total_rows?: number
          updated_at?: string
          warnings?: NonNullable<Json>
        }
        Relationships: [
          {
            foreignKeyName: "import_batches_data_source_id_fkey"
            columns: ["data_source_id"]
            isOneToOne: false
            referencedRelation: "data_sources"
            referencedColumns: ["id"]
          },
        ]
      }
      operational_areas: {
        Row: {
          active: boolean
          city: string
          created_at: string
          id: string
          lat_max: number
          lat_min: number
          lng_max: number
          lng_min: number
          name: string
          state: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          active?: boolean
          city: string
          created_at?: string
          id?: string
          lat_max: number
          lat_min: number
          lng_max: number
          lng_min: number
          name: string
          state?: string
          updated_at?: string
        }
        Update: {
          active?: boolean
          city?: string
          created_at?: string
          id?: string
          lat_max?: number
          lat_min?: number
          lng_max?: number
          lng_min?: number
          name?: string
          state?: string
          updated_at?: string
        }
        Relationships: []
      }
      operational_visits: {
        Row: {
          address_id: string | null
          anomaly_reason: string | null
          city: string | null
          cod_summary: string | null
          contract_number: string | null
          created_at: string
          destination_address: string | null
          end_time: string | null
          full_geocode_address: string | null
          geo_source: string | null
          house_number: string | null
          id: string
          neighborhood: string | null
          normalized_address: string | null
          postal_code: string | null
          registration_date: string
          snapshot_address: string | null
          snapshot_latitude: number | null
          snapshot_longitude: number | null
          source_rule: Database["public"]["Enums"]["visit_source_rule_enum"]
          start_time: string | null
          state: string | null
          stop_reason: string | null
          street_name: string | null
          technician_id: string
          total_service_orders: number
          updated_at: string
          visit_anomaly: boolean
          visit_type: string | null
          work_order: string | null
        }
        ComputedFields: never
        Insert: {
          address_id?: string | null
          anomaly_reason?: string | null
          city?: string | null
          cod_summary?: string | null
          contract_number?: string | null
          created_at?: string
          destination_address?: string | null
          end_time?: string | null
          full_geocode_address?: string | null
          geo_source?: string | null
          house_number?: string | null
          id?: string
          neighborhood?: string | null
          normalized_address?: string | null
          postal_code?: string | null
          registration_date: string
          snapshot_address?: string | null
          snapshot_latitude?: number | null
          snapshot_longitude?: number | null
          source_rule: Database["public"]["Enums"]["visit_source_rule_enum"]
          start_time?: string | null
          state?: string | null
          stop_reason?: string | null
          street_name?: string | null
          technician_id: string
          total_service_orders?: number
          updated_at?: string
          visit_anomaly?: boolean
          visit_type?: string | null
          work_order?: string | null
        }
        Update: {
          address_id?: string | null
          anomaly_reason?: string | null
          city?: string | null
          cod_summary?: string | null
          contract_number?: string | null
          created_at?: string
          destination_address?: string | null
          end_time?: string | null
          full_geocode_address?: string | null
          geo_source?: string | null
          house_number?: string | null
          id?: string
          neighborhood?: string | null
          normalized_address?: string | null
          postal_code?: string | null
          registration_date?: string
          snapshot_address?: string | null
          snapshot_latitude?: number | null
          snapshot_longitude?: number | null
          source_rule?: Database["public"]["Enums"]["visit_source_rule_enum"]
          start_time?: string | null
          state?: string | null
          stop_reason?: string | null
          street_name?: string | null
          technician_id?: string
          total_service_orders?: number
          updated_at?: string
          visit_anomaly?: boolean
          visit_type?: string | null
          work_order?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "operational_visits_address_id_fkey"
            columns: ["address_id"]
            isOneToOne: false
            referencedRelation: "addresses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "operational_visits_technician_id_fkey"
            columns: ["technician_id"]
            isOneToOne: false
            referencedRelation: "technicians"
            referencedColumns: ["id"]
          },
        ]
      }
      raw_attendances: {
        Row: {
          address_id: string | null
          attendance_hash: string
          bairro: string | null
          cep: string | null
          cidade: string | null
          cod: string
          complemento: string | null
          consolidation_discard_reason: string | null
          consolidation_processed_at: string | null
          consolidation_status: string | null
          contract_number: string | null
          data_source_id: string | null
          destination_address: string
          end_time: string | null
          full_geocode_address: string | null
          house_number: string | null
          id: string
          import_batch_id: string | null
          imported_at: string
          neighborhood: string | null
          normalized_address: string
          number_raw: string | null
          numero: string | null
          operational_visit_id: string | null
          pais: string | null
          registration_date: string
          service_order: string
          source_layout_version: string | null
          source_record_id: string | null
          start_time: string | null
          street_name: string | null
          technician_id: string
          technician_name_original: string
          tipo_os_raw: string | null
          uf: string | null
          work_order: string | null
        }
        ComputedFields: never
        Insert: {
          address_id?: string | null
          attendance_hash: string
          bairro?: string | null
          cep?: string | null
          cidade?: string | null
          cod: string
          complemento?: string | null
          consolidation_discard_reason?: string | null
          consolidation_processed_at?: string | null
          consolidation_status?: string | null
          contract_number?: string | null
          data_source_id?: string | null
          destination_address: string
          end_time?: string | null
          full_geocode_address?: string | null
          house_number?: string | null
          id?: string
          import_batch_id?: string | null
          imported_at?: string
          neighborhood?: string | null
          normalized_address: string
          number_raw?: string | null
          numero?: string | null
          operational_visit_id?: string | null
          pais?: string | null
          registration_date: string
          service_order: string
          source_layout_version?: string | null
          source_record_id?: string | null
          start_time?: string | null
          street_name?: string | null
          technician_id: string
          technician_name_original: string
          tipo_os_raw?: string | null
          uf?: string | null
          work_order?: string | null
        }
        Update: {
          address_id?: string | null
          attendance_hash?: string
          bairro?: string | null
          cep?: string | null
          cidade?: string | null
          cod?: string
          complemento?: string | null
          consolidation_discard_reason?: string | null
          consolidation_processed_at?: string | null
          consolidation_status?: string | null
          contract_number?: string | null
          data_source_id?: string | null
          destination_address?: string
          end_time?: string | null
          full_geocode_address?: string | null
          house_number?: string | null
          id?: string
          import_batch_id?: string | null
          imported_at?: string
          neighborhood?: string | null
          normalized_address?: string
          number_raw?: string | null
          numero?: string | null
          operational_visit_id?: string | null
          pais?: string | null
          registration_date?: string
          service_order?: string
          source_layout_version?: string | null
          source_record_id?: string | null
          start_time?: string | null
          street_name?: string | null
          technician_id?: string
          technician_name_original?: string
          tipo_os_raw?: string | null
          uf?: string | null
          work_order?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "raw_attendances_address_id_fkey"
            columns: ["address_id"]
            isOneToOne: false
            referencedRelation: "addresses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "raw_attendances_data_source_id_fkey"
            columns: ["data_source_id"]
            isOneToOne: false
            referencedRelation: "data_sources"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "raw_attendances_import_batch_id_fkey"
            columns: ["import_batch_id"]
            isOneToOne: false
            referencedRelation: "import_batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "raw_attendances_operational_visit_id_fkey"
            columns: ["operational_visit_id"]
            isOneToOne: false
            referencedRelation: "operational_visits"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "raw_attendances_technician_id_fkey"
            columns: ["technician_id"]
            isOneToOne: false
            referencedRelation: "technicians"
            referencedColumns: ["id"]
          },
        ]
      }
      route_api_cache: {
        Row: {
          created_at: string
          expires_at: string | null
          id: string
          provider: string
          request_hash: string
          response_data: NonNullable<Json>
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          expires_at?: string | null
          id?: string
          provider?: string
          request_hash: string
          response_data: NonNullable<Json>
        }
        Update: {
          created_at?: string
          expires_at?: string | null
          id?: string
          provider?: string
          request_hash?: string
          response_data?: NonNullable<Json>
        }
        Relationships: []
      }
      route_waypoints: {
        Row: {
          adjustment_notes: string | null
          adjustment_reason: string | null
          created_at: string
          exclusion_reason: string | null
          geo_source: string | null
          id: string
          is_excluded: boolean
          leg_approved_distance_meters: number | null
          leg_calculated_distance_meters: number | null
          leg_calculated_duration_seconds: number | null
          manually_reordered: boolean
          operational_visit_id: string | null
          route_id: string
          sequence_number: number
          snapshot_latitude: number | null
          snapshot_longitude: number | null
          waypoint_type: Database["public"]["Enums"]["waypoint_type"] | null
        }
        ComputedFields: never
        Insert: {
          adjustment_notes?: string | null
          adjustment_reason?: string | null
          created_at?: string
          exclusion_reason?: string | null
          geo_source?: string | null
          id?: string
          is_excluded?: boolean
          leg_approved_distance_meters?: number | null
          leg_calculated_distance_meters?: number | null
          leg_calculated_duration_seconds?: number | null
          manually_reordered?: boolean
          operational_visit_id?: string | null
          route_id: string
          sequence_number: number
          snapshot_latitude?: number | null
          snapshot_longitude?: number | null
          waypoint_type?: Database["public"]["Enums"]["waypoint_type"] | null
        }
        Update: {
          adjustment_notes?: string | null
          adjustment_reason?: string | null
          created_at?: string
          exclusion_reason?: string | null
          geo_source?: string | null
          id?: string
          is_excluded?: boolean
          leg_approved_distance_meters?: number | null
          leg_calculated_distance_meters?: number | null
          leg_calculated_duration_seconds?: number | null
          manually_reordered?: boolean
          operational_visit_id?: string | null
          route_id?: string
          sequence_number?: number
          snapshot_latitude?: number | null
          snapshot_longitude?: number | null
          waypoint_type?: Database["public"]["Enums"]["waypoint_type"] | null
        }
        Relationships: [
          {
            foreignKeyName: "route_waypoints_operational_visit_id_fkey"
            columns: ["operational_visit_id"]
            isOneToOne: false
            referencedRelation: "operational_visits"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_waypoints_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
        ]
      }
      routes: {
        Row: {
          adjustment_notes: string | null
          adjustment_reason: string | null
          approved_at: string | null
          approved_by_id: string | null
          approved_by_name: string | null
          approved_distance_meters: number | null
          approved_duration_seconds: number | null
          base_address_snapshot: string | null
          base_lat_snapshot: number | null
          base_lng_snapshot: number | null
          calculated_distance_meters: number | null
          calculated_duration_seconds: number | null
          calculation_log: string | null
          created_at: string
          has_geocoding_failures: boolean | null
          has_geocoding_warnings: boolean | null
          id: string
          is_manual: boolean
          locked_at: string | null
          locked_by_id: string | null
          locked_by_name: string | null
          recalculated_at: string | null
          recalculated_by_id: string | null
          recalculated_by_name: string | null
          recalculation_reason: string | null
          recalculation_requested_at: string | null
          reopen_reason: string | null
          reopened_at: string | null
          reopened_by_id: string | null
          reopened_by_name: string | null
          route_date: string
          route_geometry: string | null
          status: Database["public"]["Enums"]["route_status_enum"]
          technician_id: string
          total_km: number | null
          total_manual_stops: number | null
          total_operational_visits: number | null
          total_visits_found: number | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          adjustment_notes?: string | null
          adjustment_reason?: string | null
          approved_at?: string | null
          approved_by_id?: string | null
          approved_by_name?: string | null
          approved_distance_meters?: number | null
          approved_duration_seconds?: number | null
          base_address_snapshot?: string | null
          base_lat_snapshot?: number | null
          base_lng_snapshot?: number | null
          calculated_distance_meters?: number | null
          calculated_duration_seconds?: number | null
          calculation_log?: string | null
          created_at?: string
          has_geocoding_failures?: boolean | null
          has_geocoding_warnings?: boolean | null
          id?: string
          is_manual?: boolean
          locked_at?: string | null
          locked_by_id?: string | null
          locked_by_name?: string | null
          recalculated_at?: string | null
          recalculated_by_id?: string | null
          recalculated_by_name?: string | null
          recalculation_reason?: string | null
          recalculation_requested_at?: string | null
          reopen_reason?: string | null
          reopened_at?: string | null
          reopened_by_id?: string | null
          reopened_by_name?: string | null
          route_date: string
          route_geometry?: string | null
          status?: Database["public"]["Enums"]["route_status_enum"]
          technician_id: string
          total_km?: number | null
          total_manual_stops?: number | null
          total_operational_visits?: number | null
          total_visits_found?: number | null
          updated_at?: string
        }
        Update: {
          adjustment_notes?: string | null
          adjustment_reason?: string | null
          approved_at?: string | null
          approved_by_id?: string | null
          approved_by_name?: string | null
          approved_distance_meters?: number | null
          approved_duration_seconds?: number | null
          base_address_snapshot?: string | null
          base_lat_snapshot?: number | null
          base_lng_snapshot?: number | null
          calculated_distance_meters?: number | null
          calculated_duration_seconds?: number | null
          calculation_log?: string | null
          created_at?: string
          has_geocoding_failures?: boolean | null
          has_geocoding_warnings?: boolean | null
          id?: string
          is_manual?: boolean
          locked_at?: string | null
          locked_by_id?: string | null
          locked_by_name?: string | null
          recalculated_at?: string | null
          recalculated_by_id?: string | null
          recalculated_by_name?: string | null
          recalculation_reason?: string | null
          recalculation_requested_at?: string | null
          reopen_reason?: string | null
          reopened_at?: string | null
          reopened_by_id?: string | null
          reopened_by_name?: string | null
          route_date?: string
          route_geometry?: string | null
          status?: Database["public"]["Enums"]["route_status_enum"]
          technician_id?: string
          total_km?: number | null
          total_manual_stops?: number | null
          total_operational_visits?: number | null
          total_visits_found?: number | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "routes_technician_id_fkey"
            columns: ["technician_id"]
            isOneToOne: false
            referencedRelation: "technicians"
            referencedColumns: ["id"]
          },
        ]
      }
      service_groups: {
        Row: {
          active: boolean
          created_at: string
          grupo_os: string
          id: string
          notes: string | null
          segmento: string | null
          tipo_os: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          active?: boolean
          created_at?: string
          grupo_os: string
          id?: string
          notes?: string | null
          segmento?: string | null
          tipo_os: string
          updated_at?: string
        }
        Update: {
          active?: boolean
          created_at?: string
          grupo_os?: string
          id?: string
          notes?: string | null
          segmento?: string | null
          tipo_os?: string
          updated_at?: string
        }
        Relationships: []
      }
      technicians: {
        Row: {
          active: boolean
          base_address: string | null
          base_address_id: string | null
          coordinator_profile_id: string | null
          created_at: string
          geocode_status: Database["public"]["Enums"]["geocode_status_enum"]
          id: string
          lat: number | null
          lng: number | null
          login: string | null
          normalized_name: string
          notes: string | null
          operational_area_id: string | null
          registration_source: string
          segmento: string | null
          supervisor_profile_id: string | null
          technician_name: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          active?: boolean
          base_address?: string | null
          base_address_id?: string | null
          coordinator_profile_id?: string | null
          created_at?: string
          geocode_status?: Database["public"]["Enums"]["geocode_status_enum"]
          id?: string
          lat?: number | null
          lng?: number | null
          login?: string | null
          normalized_name: string
          notes?: string | null
          operational_area_id?: string | null
          registration_source?: string
          segmento?: string | null
          supervisor_profile_id?: string | null
          technician_name: string
          updated_at?: string
        }
        Update: {
          active?: boolean
          base_address?: string | null
          base_address_id?: string | null
          coordinator_profile_id?: string | null
          created_at?: string
          geocode_status?: Database["public"]["Enums"]["geocode_status_enum"]
          id?: string
          lat?: number | null
          lng?: number | null
          login?: string | null
          normalized_name?: string
          notes?: string | null
          operational_area_id?: string | null
          registration_source?: string
          segmento?: string | null
          supervisor_profile_id?: string | null
          technician_name?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "technicians_base_address_id_fkey"
            columns: ["base_address_id"]
            isOneToOne: false
            referencedRelation: "addresses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "technicians_coordinator_profile_fk"
            columns: ["coordinator_profile_id"]
            isOneToOne: false
            referencedRelation: "user_profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "technicians_operational_area_fk"
            columns: ["operational_area_id"]
            isOneToOne: false
            referencedRelation: "operational_areas"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "technicians_supervisor_profile_fk"
            columns: ["supervisor_profile_id"]
            isOneToOne: false
            referencedRelation: "user_profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      user_audit_log: {
        Row: {
          action: string
          actor_profile_id: string | null
          actor_user_id: string | null
          created_at: string
          details: NonNullable<Json>
          id: string
          target_downtime_code_id: string | null
          target_operational_area_id: string | null
          target_service_group_id: string | null
          target_technician_id: string | null
          target_user_profile_id: string | null
        }
        ComputedFields: never
        Insert: {
          action: string
          actor_profile_id?: string | null
          actor_user_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          id?: string
          target_downtime_code_id?: string | null
          target_operational_area_id?: string | null
          target_service_group_id?: string | null
          target_technician_id?: string | null
          target_user_profile_id?: string | null
        }
        Update: {
          action?: string
          actor_profile_id?: string | null
          actor_user_id?: string | null
          created_at?: string
          details?: NonNullable<Json>
          id?: string
          target_downtime_code_id?: string | null
          target_operational_area_id?: string | null
          target_service_group_id?: string | null
          target_technician_id?: string | null
          target_user_profile_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "user_audit_log_actor_profile_id_fkey"
            columns: ["actor_profile_id"]
            isOneToOne: false
            referencedRelation: "user_profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_audit_log_target_downtime_code_id_fkey"
            columns: ["target_downtime_code_id"]
            isOneToOne: false
            referencedRelation: "downtime_codes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_audit_log_target_operational_area_id_fkey"
            columns: ["target_operational_area_id"]
            isOneToOne: false
            referencedRelation: "operational_areas"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_audit_log_target_service_group_id_fkey"
            columns: ["target_service_group_id"]
            isOneToOne: false
            referencedRelation: "service_groups"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_audit_log_target_technician_id_fkey"
            columns: ["target_technician_id"]
            isOneToOne: false
            referencedRelation: "technicians"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_audit_log_target_user_profile_id_fkey"
            columns: ["target_user_profile_id"]
            isOneToOne: false
            referencedRelation: "user_profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      user_extra_permissions: {
        Row: {
          active: boolean
          grant_reason: string | null
          granted_at: string
          granted_by: string | null
          id: string
          permission: string
          revoke_reason: string | null
          revoked_at: string | null
          revoked_by: string | null
          updated_at: string
          user_profile_id: string
        }
        ComputedFields: never
        Insert: {
          active?: boolean
          grant_reason?: string | null
          granted_at?: string
          granted_by?: string | null
          id?: string
          permission: string
          revoke_reason?: string | null
          revoked_at?: string | null
          revoked_by?: string | null
          updated_at?: string
          user_profile_id: string
        }
        Update: {
          active?: boolean
          grant_reason?: string | null
          granted_at?: string
          granted_by?: string | null
          id?: string
          permission?: string
          revoke_reason?: string | null
          revoked_at?: string | null
          revoked_by?: string | null
          updated_at?: string
          user_profile_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "user_extra_permissions_user_profile_id_fkey"
            columns: ["user_profile_id"]
            isOneToOne: false
            referencedRelation: "user_profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      user_profiles: {
        Row: {
          auth_user_id: string
          created_at: string
          created_by: string | null
          email: string
          full_name: string | null
          id: string
          last_login_at: string | null
          role: Database["public"]["Enums"]["app_role"]
          status: Database["public"]["Enums"]["user_status"]
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          auth_user_id: string
          created_at?: string
          created_by?: string | null
          email: string
          full_name?: string | null
          id?: string
          last_login_at?: string | null
          role?: Database["public"]["Enums"]["app_role"]
          status?: Database["public"]["Enums"]["user_status"]
          updated_at?: string
        }
        Update: {
          auth_user_id?: string
          created_at?: string
          created_by?: string | null
          email?: string
          full_name?: string | null
          id?: string
          last_login_at?: string | null
          role?: Database["public"]["Enums"]["app_role"]
          status?: Database["public"]["Enums"]["user_status"]
          updated_at?: string
        }
        Relationships: []
      }
      user_technician_assignments: {
        Row: {
          active: boolean
          assigned_by: string | null
          created_at: string
          id: string
          technician_id: string
          updated_at: string
          user_profile_id: string
        }
        ComputedFields: never
        Insert: {
          active?: boolean
          assigned_by?: string | null
          created_at?: string
          id?: string
          technician_id: string
          updated_at?: string
          user_profile_id: string
        }
        Update: {
          active?: boolean
          assigned_by?: string | null
          created_at?: string
          id?: string
          technician_id?: string
          updated_at?: string
          user_profile_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "user_technician_assignments_assigned_by_fkey"
            columns: ["assigned_by"]
            isOneToOne: false
            referencedRelation: "user_profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_technician_assignments_technician_id_fkey"
            columns: ["technician_id"]
            isOneToOne: false
            referencedRelation: "technicians"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_technician_assignments_user_profile_id_fkey"
            columns: ["user_profile_id"]
            isOneToOne: false
            referencedRelation: "user_profiles"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      backfill_address_coords_to_visits: {
        Args: { p_address_id: string; p_lat: number; p_lng: number }
        Returns: undefined
      }
      can_mutate_technician: {
        Args: { _tech_id: string; _uid: string }
        Returns: boolean
      }
      can_perform_action: {
        Args: { _action: string; _uid?: string }
        Returns: boolean
      }
      can_see_technician: {
        Args: { _tech_id: string; _uid: string }
        Returns: boolean
      }
      detect_city_from_address: {
        Args: { p_full_address: string }
        Returns: string
      }
      execute_global_backfill: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      extract_door_number: { Args: { raw_numero: string }; Returns: string }
      extract_neighborhood_from_number: {
        Args: { raw_numero: string }
        Returns: string
      }
      fn_backfill_visit_snapshots: {
        Args: Record<PropertyKey, never>
        Returns: {
          updated_count: number
        }[]
      }
      fn_close_import_batch_error: {
        Args: { _batch_id: string; _error: string; _partial_report: Json }
        Returns: undefined
      }
      fn_close_import_batch_success: {
        Args: { _batch_id: string; _report: Json }
        Returns: undefined
      }
      fn_find_operational_area: {
        Args: { p_city: string; p_state: string }
        Returns: {
          active: boolean
          city: string
          created_at: string
          id: string
          lat_max: number
          lat_min: number
          lng_max: number
          lng_min: number
          name: string
          state: string
          updated_at: string
        }
        SetofOptions: {
          from: "*"
          to: "operational_areas"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      fn_is_coord_in_operational_area: {
        Args: { p_city: string; p_lat: number; p_lng: number; p_state: string }
        Returns: boolean
      }
      fn_mark_import_batch_processing: {
        Args: { _batch_id: string }
        Returns: undefined
      }
      fn_open_import_batch: {
        Args: {
          _file_hash: string
          _file_name: string
          _layout_version: string
          _source_code: string
          _total_rows: number
        }
        Returns: string
      }
      format_full_address_v2: {
        Args: {
          p_bairro: string
          p_cep: string
          p_cidade: string
          p_endereco: string
          p_numero: string
          p_uf: string
        }
        Returns: string
      }
      get_global_audit_stats: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      has_role: { Args: { _role: string; _uid: string }; Returns: boolean }
      is_active_non_consulta: { Args: { _uid?: string }; Returns: boolean }
      is_active_operator: { Args: { _uid?: string }; Returns: boolean }
      is_active_profile: { Args: { _uid?: string }; Returns: boolean }
      is_admin: { Args: { _uid?: string }; Returns: boolean }
      is_management: { Args: { _uid?: string }; Returns: boolean }
      my_visible_technician_ids: {
        Args: Record<PropertyKey, never>
        Returns: string[]
      }
      parse_excel_number: {
        Args: { p_numero_raw: string }
        Returns: {
          house_number: string
          neighborhood: string
        }[]
      }
      rpc_admin_essential_change_role: {
        Args: { _new_role: string; _reason: string; _target_profile_id: string }
        Returns: Json
      }
      rpc_admin_essential_disable_user: {
        Args: { _reason: string; _target_profile_id: string }
        Returns: Json
      }
      rpc_admin_essential_reactivate_user: {
        Args: { _reason: string; _target_profile_id: string }
        Returns: Json
      }
      rpc_admin_extra_permission_list: {
        Args: { _target_profile_id: string }
        Returns: {
          active: boolean
          grant_reason: string
          granted_at: string
          granted_by: string
          permission: string
          revoke_reason: string
          revoked_at: string
          revoked_by: string
          updated_at: string
        }[]
      }
      rpc_admin_extra_permission_set: {
        Args: {
          _grant: boolean
          _permission: string
          _reason: string
          _target_profile_id: string
        }
        Returns: Json
      }
      rpc_admin_technicians_list: {
        Args: {
          _dir?: string
          _filters?: Json
          _limit?: number
          _offset?: number
          _sort?: string
        }
        Returns: Json
      }
      rpc_downtime_code_create: {
        Args: {
          _classification: string
          _code: string
          _description: string
          _is_expurgo: boolean
          _notes: string
          _reason: string
          _requires_cop: boolean
        }
        Returns: string
      }
      rpc_downtime_code_set_active: {
        Args: { _active: boolean; _id: string; _reason: string }
        Returns: undefined
      }
      rpc_downtime_code_update: {
        Args: {
          _classification: string
          _description: string
          _id: string
          _is_expurgo: boolean
          _notes: string
          _reason: string
          _requires_cop: boolean
        }
        Returns: undefined
      }
      rpc_operational_area_create: {
        Args: {
          _city: string
          _lat_max: number
          _lat_min: number
          _lng_max: number
          _lng_min: number
          _name: string
          _reason: string
          _state: string
        }
        Returns: string
      }
      rpc_operational_area_set_active: {
        Args: {
          _active: boolean
          _force?: boolean
          _id: string
          _reason: string
        }
        Returns: undefined
      }
      rpc_operational_area_update: {
        Args: {
          _city: string
          _id: string
          _lat_max: number
          _lat_min: number
          _lng_max: number
          _lng_min: number
          _name: string
          _reason: string
          _state: string
        }
        Returns: undefined
      }
      rpc_service_group_create: {
        Args: {
          _grupo_os: string
          _notes: string
          _reason: string
          _segmento: string
          _tipo_os: string
        }
        Returns: string
      }
      rpc_service_group_set_active: {
        Args: { _active: boolean; _id: string; _reason: string }
        Returns: undefined
      }
      rpc_service_group_update: {
        Args: {
          _grupo_os: string
          _id: string
          _notes: string
          _reason: string
          _segmento: string
        }
        Returns: undefined
      }
      rpc_service_group_update_tipo_os: {
        Args: { _id: string; _reason: string; _tipo_os: string }
        Returns: undefined
      }
      rpc_technician_access_info: {
        Args: { _technician_id: string }
        Returns: Json
      }
      rpc_technician_audit: {
        Args: { _limit?: number; _offset?: number; _technician_id: string }
        Returns: Json
      }
      rpc_technician_set_active: {
        Args: { _active: boolean; _id: string; _reason: string }
        Returns: undefined
      }
      rpc_technician_set_base_address_admin: {
        Args: { _address_id: string; _id: string; _reason: string }
        Returns: undefined
      }
      rpc_technician_set_base_address_op: {
        Args: { _address_id: string; _id: string; _reason: string }
        Returns: undefined
      }
      rpc_technician_set_coordinator: {
        Args: { _coordinator_profile_id: string; _id: string; _reason: string }
        Returns: undefined
      }
      rpc_technician_set_supervisor: {
        Args: { _id: string; _reason: string; _supervisor_profile_id: string }
        Returns: undefined
      }
      rpc_technician_update_admin: {
        Args: {
          _id: string
          _login: string
          _notes: string
          _operational_area_id: string
          _reason: string
          _segmento: string
        }
        Returns: undefined
      }
      user_has_extra_permission: {
        Args: { _permission: string; _uid: string }
        Returns: boolean
      }
    }
    Enums: {
      app_role:
        | "admin"
        | "supervisor"
        | "gerencia"
        | "coordenacao"
        | "supervisao"
        | "consulta"
      geocode_status_enum: "pending" | "success" | "failed" | "manual"
      route_status_enum:
        | "DRAFT"
        | "READY_FOR_CALCULATION"
        | "CALCULATED"
        | "LOCKED"
      user_status: "active" | "pending" | "disabled"
      visit_source_rule_enum: "wo_grouping" | "composite_grouping"
      waypoint_type: "BASE_START" | "VISIT" | "BASE_END" | "MANUAL_STOP"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {
      app_role: [
        "admin",
        "supervisor",
        "gerencia",
        "coordenacao",
        "supervisao",
        "consulta",
      ],
      geocode_status_enum: ["pending", "success", "failed", "manual"],
      route_status_enum: [
        "DRAFT",
        "READY_FOR_CALCULATION",
        "CALCULATED",
        "LOCKED",
      ],
      user_status: ["active", "pending", "disabled"],
      visit_source_rule_enum: ["wo_grouping", "composite_grouping"],
      waypoint_type: ["BASE_START", "VISIT", "BASE_END", "MANUAL_STOP"],
    },
  },
} as const
