
export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[]

export type Database = {
  
  "metrics": {
          Tables: {
            "action": {
                  Row: {
                    "acted_amount": number | null,"acted_at": string | null,"business_id": string,"close_reason": string | null,"closed_on": string | null,"cycle": number,"dismiss_reason": Database["metrics"]['Enums']["dismiss_reason"] | null,"due_on": string | null,"first_on": string,"id": string,"link_id": string,"method_version": number,"quiet_until": string | null,"rule": Database["metrics"]['Enums']["action_rule"],"state": Database["metrics"]['Enums']["action_state"],"week_start": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "acted_amount"?: number | null,"acted_at"?: string | null,"business_id": string,"close_reason"?: string | null,"closed_on"?: string | null,"cycle"?: number,"dismiss_reason"?: Database["metrics"]['Enums']["dismiss_reason"] | null,"due_on"?: string | null,"first_on": string,"id"?: string,"link_id": string,"method_version": number,"quiet_until"?: string | null,"rule": Database["metrics"]['Enums']["action_rule"],"state": Database["metrics"]['Enums']["action_state"],"week_start"?: string | null
                  }
                  Update: {
                    "acted_amount"?: number | null,"acted_at"?: string | null,"business_id"?: string,"close_reason"?: string | null,"closed_on"?: string | null,"cycle"?: number,"dismiss_reason"?: Database["metrics"]['Enums']["dismiss_reason"] | null,"due_on"?: string | null,"first_on"?: string,"id"?: string,"link_id"?: string,"method_version"?: number,"quiet_until"?: string | null,"rule"?: Database["metrics"]['Enums']["action_rule"],"state"?: Database["metrics"]['Enums']["action_state"],"week_start"?: string | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "action_method_version_fkey"
      columns: ["method_version"]
isOneToOne: false
      referencedRelation: "action_method"
      referencedColumns: ["version"]
    }
                  ]
                },"action_certification": {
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
      foreignKeyName: "action_certification_version_fkey"
      columns: ["version"]
isOneToOne: false
      referencedRelation: "action_method"
      referencedColumns: ["version"]
    }
                  ]
                },"action_driver": {
                  Row: {
                    "action_id": string,"amount": number,"details": NonNullable<Json>,"run_id": number,"subject_id": string,"subject_kind": string
                  }
                  ComputedFields: never
                  Insert: {
                    "action_id": string,"amount": number,"details": NonNullable<Json>,"run_id": number,"subject_id": string,"subject_kind": string
                  }
                  Update: {
                    "action_id"?: string,"amount"?: number,"details"?: NonNullable<Json>,"run_id"?: number,"subject_id"?: string,"subject_kind"?: string
                  }
                  Relationships: [
                    {
      foreignKeyName: "action_driver_action_id_fkey"
      columns: ["action_id"]
isOneToOne: false
      referencedRelation: "action"
      referencedColumns: ["id"]
    }
                  ]
                },"action_event": {
                  Row: {
                    "action_id": string,"actor": string | null,"amount": number | null,"at": string,"check_ref": string | null,"cycle": number,"due_on": string | null,"id": number,"kind": string,"on_day": string,"reason": Database["metrics"]['Enums']["dismiss_reason"] | null
                  }
                  ComputedFields: never
                  Insert: {
                    "action_id": string,"actor"?: string | null,"amount"?: number | null,"at"?: string,"check_ref"?: string | null,"cycle": number,"due_on"?: string | null,"id"?: never,"kind": string,"on_day": string,"reason"?: Database["metrics"]['Enums']["dismiss_reason"] | null
                  }
                  Update: {
                    "action_id"?: string,"actor"?: string | null,"amount"?: number | null,"at"?: string,"check_ref"?: string | null,"cycle"?: number,"due_on"?: string | null,"id"?: never,"kind"?: string,"on_day"?: string,"reason"?: Database["metrics"]['Enums']["dismiss_reason"] | null
                  }
                  Relationships: [
                    {
      foreignKeyName: "action_event_action_id_fkey"
      columns: ["action_id"]
isOneToOne: false
      referencedRelation: "action"
      referencedColumns: ["id"]
    }
                  ]
                },"action_method": {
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
                },"action_plan_state": {
                  Row: {
                    "link_id": string,"method_version": number,"planned_at": string,"planned_on": string,"run_id": number,"seen": string,"some_hidden": boolean,"week_planned": string | null
                  }
                  ComputedFields: never
                  Insert: {
                    "link_id": string,"method_version": number,"planned_at": string,"planned_on": string,"run_id": number,"seen": string,"some_hidden": boolean,"week_planned"?: string | null
                  }
                  Update: {
                    "link_id"?: string,"method_version"?: number,"planned_at"?: string,"planned_on"?: string,"run_id"?: number,"seen"?: string,"some_hidden"?: boolean,"week_planned"?: string | null
                  }
                  Relationships: [
                    
                  ]
                },"action_record": {
                  Row: {
                    "action_id": string,"amount": number,"amount_soon": number | null,"as_of_date": string,"figures": NonNullable<Json>,"method_version": number,"rating": Database["metrics"]['Enums']["health_rating"],"run_id": number
                  }
                  ComputedFields: never
                  Insert: {
                    "action_id": string,"amount": number,"amount_soon"?: number | null,"as_of_date": string,"figures": NonNullable<Json>,"method_version": number,"rating": Database["metrics"]['Enums']["health_rating"],"run_id": number
                  }
                  Update: {
                    "action_id"?: string,"amount"?: number,"amount_soon"?: number | null,"as_of_date"?: string,"figures"?: NonNullable<Json>,"method_version"?: number,"rating"?: Database["metrics"]['Enums']["health_rating"],"run_id"?: number
                  }
                  Relationships: [
                    {
      foreignKeyName: "action_record_action_id_fkey"
      columns: ["action_id"]
isOneToOne: false
      referencedRelation: "action"
      referencedColumns: ["id"]
    },{
      foreignKeyName: "action_record_method_version_fkey"
      columns: ["method_version"]
isOneToOne: false
      referencedRelation: "action_method"
      referencedColumns: ["version"]
    }
                  ]
                },"benchmark_range": {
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
                },"health_feedback": {
                  Row: {
                    "answer": string,"answered_at": string,"as_of_date": string,"business_id": string,"link_id": string,"method_version": number,"rating": Database["metrics"]['Enums']["health_rating"],"user_id": string,"vital": Database["metrics"]['Enums']["health_vital"]
                  }
                  ComputedFields: never
                  Insert: {
                    "answer": string,"answered_at"?: string,"as_of_date": string,"business_id": string,"link_id": string,"method_version": number,"rating": Database["metrics"]['Enums']["health_rating"],"user_id": string,"vital": Database["metrics"]['Enums']["health_vital"]
                  }
                  Update: {
                    "answer"?: string,"answered_at"?: string,"as_of_date"?: string,"business_id"?: string,"link_id"?: string,"method_version"?: number,"rating"?: Database["metrics"]['Enums']["health_rating"],"user_id"?: string,"vital"?: Database["metrics"]['Enums']["health_vital"]
                  }
                  Relationships: [
                    {
      foreignKeyName: "health_feedback_method_version_fkey"
      columns: ["method_version"]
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
                },"insight_certification": {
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
      foreignKeyName: "insight_certification_version_fkey"
      columns: ["version"]
isOneToOne: false
      referencedRelation: "insight_method"
      referencedColumns: ["version"]
    }
                  ]
                },"insight_method": {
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
            "action_answer":
{ Args: { "p_business_id": string }; Returns: {
              "amount": number,"amount_soon": number,"as_of_date": string,"confidence": string,"figures": Json,"hidden_reason": string,"kind": string,"method_version": number,"rank_value": number,"rating": Database["metrics"]['Enums']["health_rating"],"rule": Database["metrics"]['Enums']["action_rule"],"source_as_of": string,"state": string,"vital": Database["metrics"]['Enums']["health_vital"]
            }[]
                           },
"action_entries":
{ Args: { "p_action_id": string,"p_limit"?: number,"p_offset"?: number,"p_subject_id": string }; Returns: {
              "amount": number,"bill_name": string,"due_date": string,"entry_date": string,"quantity": number,"total": number,"voucher_number": string,"voucher_type": string
            }[]
                           },
"action_why":
{ Args: { "p_action_id": string,"p_limit"?: number }; Returns: {
              "amount": number,"details": Json,"name": string,"subject_id": string,"subject_kind": string
            }[]
                           },
"actions":
{ Args: { "p_business_id": string }; Returns: {
              "acted_amount": number,"acted_at": string,"amount": number,"amount_soon": number,"as_of_date": string,"close_reason": string,"closed_on": string,"confidence": string,"cycle": number,"dismiss_reason": string,"due_on": string,"figure_status": string,"figures": Json,"first_on": string,"hidden_reason": string,"id": string,"kind": string,"method_version": number,"overdue": boolean,"rank": number,"rating": string,"returns_on": string,"rule": string,"source_as_of": string,"state": string,"vital": string
            }[]
                           },
"admin_access":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
"admin_cancel":
{ Args: { "p_invite_id": string }; Returns: string
                           },
"admin_check":
{ Args: { "p_check_id": string }; Returns: string
                           },
"admin_find":
{ Args: { "p_text": string }; Returns: {
              "books_from": string,"company_id": string,"last_synced_at": string,"name": string,"state": string,"twin": boolean
            }[]
                           },
"admin_invite":
{ Args: { "p_check_id": string,"p_email": string,"p_name": string,"p_sector": string,"p_state": string,"p_type": string }; Returns: Json
                           },
"admin_remove_owner":
{ Args: { "p_business_id": string,"p_user_id": string }; Returns: string
                           },
"admin_start_check":
{ Args: { "p_company_id": string,"p_name": string }; Returns: string
                           },
"admin_state":
{ Args: Record<PropertyKey, never>; Returns: Json
                           },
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
"calc_drivers":
{ Args: { "p_at": string,"p_figures": Json,"p_link_id": string,"p_rule": Database["metrics"]['Enums']["action_rule"] }; Returns: {
              "amount": number,"details": Json,"subject_id": string,"subject_kind": string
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
"cancel_person_invite":
{ Args: { "p_invite_id": string }; Returns: string
                           },
"claim_invitation":
{ Args: { "p_code": string }; Returns: string
                           },
"classic_dashboard":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"comparison_basis": string,"comparison_value": number,"item": string,"part": string,"reason": string,"source_as_of": string,"status": string,"value": number
            }[]
                           },
"consent_company":
{ Args: { "p_business_id": string }; Returns: Json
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
"health_detail":
{ Args: { "p_business_id": string,"p_vital": Database["metrics"]['Enums']["health_vital"] }; Returns: Json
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
"insight_answer":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"code": string,"figures": Json,"hidden_reason": string,"kind": string,"method_version": number,"provisional": boolean,"rank": number,"source_as_of": string,"state": string
            }[]
                           },
"insights":
{ Args: { "p_business_id": string }; Returns: {
              "as_of_date": string,"code": string,"figures": Json,"hidden_reason": string,"kind": string,"method_version": number,"provisional": boolean,"rank": number,"source_as_of": string,"state": string
            }[]
                           },
"invite_person":
{ Args: { "p_business_id": string,"p_email": string }; Returns: Json
                           },
"is_working_day":
{ Args: { "p_day": string,"p_def": Json }; Returns: boolean
                           },
"judge_actions":
{ Args: { "p_def": Json,"p_fig": Json,"p_vit": Json }; Returns: {
              "amount": number,"amount_soon": number,"confidence": string,"kind": string,"rank_value": number,"rating": Database["metrics"]['Enums']["health_rating"],"rule": Database["metrics"]['Enums']["action_rule"],"state": string,"vital": Database["metrics"]['Enums']["health_vital"]
            }[]
                           },
"judge_insights":
{ Args: { "p_cards": Json,"p_def": Json,"p_fig": Json,"p_health": Json,"p_vit": Json }; Returns: {
              "code": string,"figures": Json,"hidden_reason": string,"kind": string,"rank": number,"state": string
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
"my_invitation":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"people":
{ Args: { "p_business_id": string }; Returns: Json
                           },
"plan_actions":
{ Args: { "p_link_id": string,"p_run_id": number,"p_today": string }; Returns: undefined
                           },
"rate_vitals":
{ Args: { "p_def": Json,"p_fig": Json }; Returns: {
              "rating": Database["metrics"]['Enums']["health_rating"],"test": string,"vital": Database["metrics"]['Enums']["health_vital"]
            }[]
                           },
"readable_action":
{ Args: { "p_action_id": string }; Returns: {
              "amount": number,"amount_soon": number,"as_of_date": string,"business_id": string,"id": string,"link_id": string,"rule": Database["metrics"]['Enums']["action_rule"]
            }[]
                           },
"record_figure_check":
{ Args: { "p_action_id": string,"p_ref": string,"p_right": boolean }; Returns: undefined
                           },
"record_health":
{ Args: Record<PropertyKey, never>; Returns: number
                           },
"refresh_link":
{ Args: { "p_link_id": string }; Returns: string
                           },
"reject_company":
{ Args: { "p_business_id": string }; Returns: string
                           },
"remove_person":
{ Args: { "p_business_id": string,"p_user_id": string }; Returns: string
                           },
"run_actions":
{ Args: Record<PropertyKey, never>; Returns: number
                           },
"run_refresh":
{ Args: Record<PropertyKey, never>; Returns: string
                           },
"save_health_feedback":
{ Args: { "p_answer": string,"p_business_id": string,"p_rating": Database["metrics"]['Enums']["health_rating"],"p_vital": Database["metrics"]['Enums']["health_vital"] }; Returns: undefined
                           },
"score_vitals":
{ Args: { "p_def": Json,"p_ratings": (Database["metrics"]['Enums']["health_rating"])[] }; Returns: {
              "band": string,"rated": number,"score": number
            }[]
                           },
"set_business_type":
{ Args: { "p_business_id": string,"p_type": "distributor"|"retailer"|"distributor_retailer" }; Returns: undefined
                           },
"states_seen":
{ Args: { "p_states": (string)[] }; Returns: string
                           },
"tap_action":
{ Args: { "p_action_id": string,"p_reason"?: string,"p_tap": string }; Returns: string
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
            "action_rule": "supplier_bills"|"overdue_collections"|"unsold_stock"|"margin_fall"|"sales_fall","action_state": "open"|"held"|"done"|"dismissed"|"closed","cert_level": "provisional"|"certified","dismiss_reason": "already_handled"|"figure_looks_wrong"|"not_relevant","gate": "G1"|"G2"|"G3"|"G4","gate_state": "pass"|"partial"|"fail"|"needs_confirmation"|"not_applicable","health_rating": "healthy"|"watch"|"act_now","health_vital": "cash"|"margin"|"collections"|"stock"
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
            "action_rule": ["supplier_bills", "overdue_collections", "unsold_stock", "margin_fall", "sales_fall"],"action_state": ["open", "held", "done", "dismissed", "closed"],"cert_level": ["provisional", "certified"],"dismiss_reason": ["already_handled", "figure_looks_wrong", "not_relevant"],"gate": ["G1", "G2", "G3", "G4"],"gate_state": ["pass", "partial", "fail", "needs_confirmation", "not_applicable"],"health_rating": ["healthy", "watch", "act_now"],"health_vital": ["cash", "margin", "collections", "stock"]
          }
        }
} as const
