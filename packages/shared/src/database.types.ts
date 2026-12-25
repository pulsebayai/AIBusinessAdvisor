
export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[]

export type Database = {
  
  "metrics": {
          Tables: {
            "benchmark_range": {
                  Row: {
                    "basis_note": string,"business_type": "distributor"|"retailer"|"distributor_retailer","confidence": string,"high": number,"low": number,"sector": "electronics"|"liquor"|"edible_oil","source": string,"source_period": string,"unit": string,"vital": Database["metrics"]['Enums']["health_vital"]
                  }
                  ComputedFields: never
                  Insert: {
                    "basis_note": string,"business_type": "distributor"|"retailer"|"distributor_retailer","confidence": string,"high": number,"low": number,"sector": "electronics"|"liquor"|"edible_oil","source": string,"source_period": string,"unit": string,"vital": Database["metrics"]['Enums']["health_vital"]
                  }
                  Update: {
                    "basis_note"?: string,"business_type"?: "distributor"|"retailer"|"distributor_retailer","confidence"?: string,"high"?: number,"low"?: number,"sector"?: "electronics"|"liquor"|"edible_oil","source"?: string,"source_period"?: string,"unit"?: string,"vital"?: Database["metrics"]['Enums']["health_vital"]
                  }
                  Relationships: [
                    
                  ]
                },"data_gate_status": {
                  Row: {
                    "business_id": string,"gate": Database["metrics"]['Enums']["gate"],"measures": NonNullable<Json>,"reason": string,"run_id": number,"state": Database["metrics"]['Enums']["gate_state"]
                  }
                  ComputedFields: never
                  Insert: {
                    "business_id": string,"gate": Database["metrics"]['Enums']["gate"],"measures": NonNullable<Json>,"reason": string,"run_id": number,"state": Database["metrics"]['Enums']["gate_state"]
                  }
                  Update: {
                    "business_id"?: string,"gate"?: Database["metrics"]['Enums']["gate"],"measures"?: NonNullable<Json>,"reason"?: string,"run_id"?: number,"state"?: Database["metrics"]['Enums']["gate_state"]
                  }
                  Relationships: [
                    {
      foreignKeyName: "data_gate_status_run_id_fkey"
      columns: ["run_id"]
isOneToOne: false
      referencedRelation: "metric_run"
      referencedColumns: ["id"]
    }
                  ]
                },"health_certification": {
                  Row: {
                    "approved_by_ref": string,"approved_on": string,"level": Database["metrics"]['Enums']["cert_level"],"revoked_on": string | null,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "approved_by_ref": string,"approved_on": string,"level": Database["metrics"]['Enums']["cert_level"],"revoked_on"?: string | null,"version": number
                  }
                  Update: {
                    "approved_by_ref"?: string,"approved_on"?: string,"level"?: Database["metrics"]['Enums']["cert_level"],"revoked_on"?: string | null,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "health_certification_version_fkey"
      columns: ["version"]
isOneToOne: false
      referencedRelation: "health_method"
      referencedColumns: ["version"]
    }
                  ]
                },"health_method": {
                  Row: {
                    "definition": NonNullable<Json>,"definition_sha": string,"is_current": boolean,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "definition": NonNullable<Json>,"definition_sha": string,"is_current"?: boolean,"version": number
                  }
                  Update: {
                    "definition"?: NonNullable<Json>,"definition_sha"?: string,"is_current"?: boolean,"version"?: number
                  }
                  Relationships: [
                    
                  ]
                },"health_snapshot": {
                  Row: {
                    "as_of_date": string,"business_id": string,"figures": NonNullable<Json>,"link_id": string,"method_version": number,"points": number | null,"rating": Database["metrics"]['Enums']["health_rating"] | null,"reason": string | null,"recorded_at": string,"run_id": number,"status": string,"test": string | null,"vital": Database["metrics"]['Enums']["health_vital"]
                  }
                  ComputedFields: never
                  Insert: {
                    "as_of_date": string,"business_id": string,"figures": NonNullable<Json>,"link_id": string,"method_version": number,"points"?: number | null,"rating"?: Database["metrics"]['Enums']["health_rating"] | null,"reason"?: string | null,"recorded_at"?: string,"run_id": number,"status": string,"test"?: string | null,"vital": Database["metrics"]['Enums']["health_vital"]
                  }
                  Update: {
                    "as_of_date"?: string,"business_id"?: string,"figures"?: NonNullable<Json>,"link_id"?: string,"method_version"?: number,"points"?: number | null,"rating"?: Database["metrics"]['Enums']["health_rating"] | null,"reason"?: string | null,"recorded_at"?: string,"run_id"?: number,"status"?: string,"test"?: string | null,"vital"?: Database["metrics"]['Enums']["health_vital"]
                  }
                  Relationships: [
                    {
      foreignKeyName: "health_snapshot_method_version_fkey"
      columns: ["method_version"]
isOneToOne: false
      referencedRelation: "health_method"
      referencedColumns: ["version"]
    }
                  ]
                },"metric_certification": {
                  Row: {
                    "approved_by_ref": string,"approved_on": string,"code": string,"level": Database["metrics"]['Enums']["cert_level"],"revoked_on": string | null,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "approved_by_ref": string,"approved_on": string,"code": string,"level": Database["metrics"]['Enums']["cert_level"],"revoked_on"?: string | null,"version": number
                  }
                  Update: {
                    "approved_by_ref"?: string,"approved_on"?: string,"code"?: string,"level"?: Database["metrics"]['Enums']["cert_level"],"revoked_on"?: string | null,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "metric_certification_code_version_fkey"
      columns: ["code","version"]
isOneToOne: false
      referencedRelation: "metric_definition"
      referencedColumns: ["code","version"]
    }
                  ]
                },"metric_definition": {
                  Row: {
                    "areas": (string)[],"code": string,"definition": NonNullable<Json>,"definition_sha": string,"gates": (Database["metrics"]['Enums']["gate"])[],"is_current": boolean,"label": string,"unit": string,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "areas": (string)[],"code": string,"definition": NonNullable<Json>,"definition_sha": string,"gates"?: (Database["metrics"]['Enums']["gate"])[],"is_current"?: boolean,"label": string,"unit": string,"version": number
                  }
                  Update: {
                    "areas"?: (string)[],"code"?: string,"definition"?: NonNullable<Json>,"definition_sha"?: string,"gates"?: (Database["metrics"]['Enums']["gate"])[],"is_current"?: boolean,"label"?: string,"unit"?: string,"version"?: number
                  }
                  Relationships: [
                    
                  ]
                },"metric_run": {
                  Row: {
                    "as_of_date": string,"business_id": string,"error_sqlstate": string | null,"finished_at": string,"id": number,"link_id": string,"mapping_run_id": number,"source_as_of": string,"started_at": string,"status": string
                  }
                  ComputedFields: never
                  Insert: {
                    "as_of_date": string,"business_id": string,"error_sqlstate"?: string | null,"finished_at"?: string,"id"?: never,"link_id": string,"mapping_run_id": number,"source_as_of": string,"started_at": string,"status": string
                  }
                  Update: {
                    "as_of_date"?: string,"business_id"?: string,"error_sqlstate"?: string | null,"finished_at"?: string,"id"?: never,"link_id"?: string,"mapping_run_id"?: number,"source_as_of"?: string,"started_at"?: string,"status"?: string
                  }
                  Relationships: [
                    
                  ]
                },"metric_snapshot": {
                  Row: {
                    "as_of_date": string,"business_id": string,"code": string,"comparison_basis": string,"comparison_value": number | null,"inputs": NonNullable<Json>,"run_id": number,"source_as_of": string,"sources": (string)[],"subject_id": string,"subject_kind": string,"value": number | null,"version": number
                  }
                  ComputedFields: never
                  Insert: {
                    "as_of_date": string,"business_id": string,"code": string,"comparison_basis"?: string,"comparison_value"?: number | null,"inputs": NonNullable<Json>,"run_id": number,"source_as_of": string,"sources": (string)[],"subject_id"?: string,"subject_kind"?: string,"value"?: number | null,"version": number
                  }
                  Update: {
                    "as_of_date"?: string,"business_id"?: string,"code"?: string,"comparison_basis"?: string,"comparison_value"?: number | null,"inputs"?: NonNullable<Json>,"run_id"?: number,"source_as_of"?: string,"sources"?: (string)[],"subject_id"?: string,"subject_kind"?: string,"value"?: number | null,"version"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "metric_snapshot_code_version_fkey"
      columns: ["code","version"]
isOneToOne: false
      referencedRelation: "metric_definition"
      referencedColumns: ["code","version"]
    },{
      foreignKeyName: "metric_snapshot_run_id_fkey"
      columns: ["run_id"]
isOneToOne: false
      referencedRelation: "metric_run"
      referencedColumns: ["id"]
    }
                  ]
                }
          }
          Views: {
            [_ in never]: never
          }
          Functions: {
            "books_start":
{ Args: { "p_link_id": string }; Returns: string
                           },
"business_metrics":
{ Args: { "p_business_id": string,"p_codes"?: (string)[] }; Returns: {
              "as_of_date": string,"certification": string,"code": string,"comparison_basis": string,"comparison_value": number,"label": string,"reason": string,"source_as_of": string,"status": string,"unit": string,"value": number,"version": number
            }[]
                           },
"calc_bills":
{ Args: { "p_at": string,"p_link_id": string }; Returns: {
              "code": string,"inputs": Json,"subject_id": string,"subject_kind": string,"value": number
            }[]
                           },
"calc_gates":
{ Args: { "p_at": string,"p_link_id": string }; Returns: {
              "gate": Database["metrics"]['Enums']["gate"],"measures": Json,"reason": string,"state": Database["metrics"]['Enums']["gate_state"]
            }[]
                           },
"calc_ledger":
{ Args: { "p_at": string,"p_link_id": string }; Returns: {
              "code": string,"inputs": Json,"subject_id": string,"subject_kind": string,"value": number
            }[]
                           },
"calc_stock":
{ Args: { "p_at": string,"p_link_id": string }; Returns: {
              "code": string,"inputs": Json,"subject_id": string,"subject_kind": string,"value": number
            }[]
                           },
"calc_values":
{ Args: { "p_at": string,"p_link_id": string }; Returns: {
              "code": string,"inputs": Json,"subject_id": string,"subject_kind": string,"value": number
            }[]
                           },
"classic_dashboard":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"comparison_basis": string,"comparison_value": number,"item": string,"part": string,"reason": string,"source_as_of": string,"status": string,"value": number
            }[]
                           },
"consent_text":
{ Args: Record<PropertyKey, never>; Returns: {
              "body": Json,"reviewed": boolean,"version": string
            }[]
                           },
"current_run":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"is_current": boolean,"run_id": number
            }[]
                           },
"data_checks":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"gate": string,"is_current": boolean,"measures": Json,"reason": string,"state": string
            }[]
                           },
"data_connection":
{ Args: { "p_business_id": string }; Returns: {
              "agreed_at": string,"business_id": string,"can_give": boolean,"can_manage": boolean,"consent_state": string,"deleted_at": string,"last_tally_sync": string,"linked": boolean,"withdrawn_at": string
            }[]
                           },
"data_problems":
{ Args: { "p_business_id": string }; Returns: {
              "affected": number,"problem": string,"subject_name": string,"total": number
            }[]
                           },
"data_status":
{ Args: { "p_business_id"?: string }; Returns: {
              "area": string,"as_of": string,"business_id": string,"reason": string,"status": string
            }[]
                           },
"give_consent":
{ Args: { "p_business_id": string,"p_version": string }; Returns: string
                           },
"health_ranges":
{ Args: { "p_business_id": string }; Returns: {
              "basis_note": string,"confidence": string,"high": number,"low": number,"source": string,"source_period": string,"unit": string,"vital": string
            }[]
                           },
"health_score":
{ Args: { "p_business_id": string }; Returns: {
              "band": string,"method_version": number,"needed": number,"previous_date": string,"previous_score": number,"rated": number,"score": number
            }[]
                           },
"health_vitals":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"certification": string,"comparison_basis": string,"figures": Json,"method_version": number,"points": number,"rating": string,"reason": string,"source_as_of": string,"status": string,"test": string,"vital": string
            }[]
                           },
"maintain":
{ Args: Record<PropertyKey, never>; Returns: undefined
                           },
"metric_answer":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"certification": string,"code": string,"comparison_basis": string,"comparison_value": number,"label": string,"reason": string,"source_as_of": string,"status": string,"unit": string,"value": number,"version": number
            }[]
                           },
"rate_vitals":
{ Args: { "p_def": Json,"p_fig": Json }; Returns: {
              "rating": Database["metrics"]['Enums']["health_rating"],"test": string,"vital": Database["metrics"]['Enums']["health_vital"]
            }[]
                           },
"record_health":
{ Args: Record<PropertyKey, never>; Returns: number
                           },
"refresh_link":
{ Args: { "p_link_id": string }; Returns: string
                           },
"run_refresh":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"score_vitals":
{ Args: { "p_def": Json,"p_ratings": (Database["metrics"]['Enums']["health_rating"])[] }; Returns: {
              "band": string,"rated": number,"score": number
            }[]
                           },
"today_checks":
{ Args: { "p_business_id"?: string }; Returns: {
              "areas_checking": (string)[],"as_of": string,"business_id": string,"checks_status": string,"reason": string
            }[]
                           },
"today_header":
{ Args: { "p_business_id"?: string }; Returns: {
              "as_of": string,"business_id": string,"business_name": string,"freshness_status": string,"role": string,"sector": string
            }[]
                           },
"vital_answer":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"certification": string,"comparison_basis": string,"figures": Json,"method_version": number,"points": number,"rating": Database["metrics"]['Enums']["health_rating"],"reason": string,"source_as_of": string,"status": string,"test": string,"vital": Database["metrics"]['Enums']["health_vital"]
            }[]
                           },
"withdraw_consent":
{ Args: { "p_business_id": string }; Returns: string
                           }
          }
          Enums: {
            "cert_level": "provisional"|"certified","gate": "G1"|"G2"|"G3"|"G4","gate_state": "pass"|"partial"|"fail"|"needs_confirmation"|"not_applicable","health_rating": "healthy"|"watch"|"act_now","health_vital": "cash"|"margin"|"collections"|"stock"
          }
          CompositeTypes: {
            [_ in never]: never
          }
        }
}

type DatabaseWithoutInternals = Omit<Database, '__InternalSupabase'>

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "metrics">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
  ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
      Row: infer R
    }
    ? R
    : never
  : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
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
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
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
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never
> = DefaultSchemaEnumNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
  ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
  : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never
> = PublicCompositeTypeNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
  ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
  : never

export const Constants = {
  "metrics": {
          Enums: {
            "cert_level": ["provisional", "certified"],"gate": ["G1", "G2", "G3", "G4"],"gate_state": ["pass", "partial", "fail", "needs_confirmation", "not_applicable"],"health_rating": ["healthy", "watch", "act_now"],"health_vital": ["cash", "margin", "collections", "stock"]
          }
        }
} as const
