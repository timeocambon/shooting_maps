export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  public: {
    Tables: {
      admin_users: {
        Row: {
          created_at: string
          display_name: string | null
          role: Database["public"]["Enums"]["admin_role"]
          updated_at: string
          user_id: string
        }
        Insert: {
          created_at?: string
          display_name?: string | null
          role?: Database["public"]["Enums"]["admin_role"]
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          display_name?: string | null
          role?: Database["public"]["Enums"]["admin_role"]
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      app_settings: {
        Row: {
          description: string | null
          key: string
          updated_at: string
          updated_by: string | null
          value: Json
        }
        Insert: {
          description?: string | null
          key: string
          updated_at?: string
          updated_by?: string | null
          value: Json
        }
        Update: {
          description?: string | null
          key?: string
          updated_at?: string
          updated_by?: string | null
          value?: Json
        }
        Relationships: []
      }
      categories: {
        Row: {
          created_at: string
          id: string
          is_active: boolean
          label: string
          slug: string
          sort_order: number
          updated_at: string
        }
        Insert: {
          created_at?: string
          id?: string
          is_active?: boolean
          label: string
          slug: string
          sort_order?: number
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          is_active?: boolean
          label?: string
          slug?: string
          sort_order?: number
          updated_at?: string
        }
        Relationships: []
      }
      moderation_actions: {
        Row: {
          action: string
          actor_user_id: string | null
          created_at: string
          details: Json
          entity_id: string
          entity_type: string
          id: number
          next_state: string | null
          previous_state: string | null
        }
        Insert: {
          action: string
          actor_user_id?: string | null
          created_at?: string
          details?: Json
          entity_id: string
          entity_type: string
          id?: never
          next_state?: string | null
          previous_state?: string | null
        }
        Update: {
          action?: string
          actor_user_id?: string | null
          created_at?: string
          details?: Json
          entity_id?: string
          entity_type?: string
          id?: never
          next_state?: string | null
          previous_state?: string | null
        }
        Relationships: []
      }
      proposal_change_requests: {
        Row: {
          closed_at: string | null
          id: string
          proposal_id: string
          public_message: string
          requested_at: string
          requested_by: string | null
          responded_at: string | null
          response: string | null
          response_key_hash: string | null
        }
        Insert: {
          closed_at?: string | null
          id?: string
          proposal_id: string
          public_message: string
          requested_at?: string
          requested_by?: string | null
          responded_at?: string | null
          response?: string | null
          response_key_hash?: string | null
        }
        Update: {
          closed_at?: string | null
          id?: string
          proposal_id?: string
          public_message?: string
          requested_at?: string
          requested_by?: string | null
          responded_at?: string | null
          response?: string | null
          response_key_hash?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "proposal_change_requests_proposal_id_fkey"
            columns: ["proposal_id"]
            isOneToOne: false
            referencedRelation: "proposals"
            referencedColumns: ["id"]
          },
        ]
      }
      proposal_photos: {
        Row: {
          byte_size: number | null
          created_at: string
          credit: string | null
          detected_mime_type: string | null
          display_order: number
          height: number | null
          id: string
          metadata_stripped_at: string | null
          moderation_state: Database["public"]["Enums"]["photo_moderation_state"]
          original_object_path: string
          processed_object_path: string | null
          proposal_id: string
          rights_declared: boolean
          width: number | null
        }
        Insert: {
          byte_size?: number | null
          created_at?: string
          credit?: string | null
          detected_mime_type?: string | null
          display_order: number
          height?: number | null
          id?: string
          metadata_stripped_at?: string | null
          moderation_state?: Database["public"]["Enums"]["photo_moderation_state"]
          original_object_path: string
          processed_object_path?: string | null
          proposal_id: string
          rights_declared?: boolean
          width?: number | null
        }
        Update: {
          byte_size?: number | null
          created_at?: string
          credit?: string | null
          detected_mime_type?: string | null
          display_order?: number
          height?: number | null
          id?: string
          metadata_stripped_at?: string | null
          moderation_state?: Database["public"]["Enums"]["photo_moderation_state"]
          original_object_path?: string
          processed_object_path?: string | null
          proposal_id?: string
          rights_declared?: boolean
          width?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "proposal_photos_proposal_id_fkey"
            columns: ["proposal_id"]
            isOneToOne: false
            referencedRelation: "proposals"
            referencedColumns: ["id"]
          },
        ]
      }
      proposals: {
        Row: {
          charter_version: string | null
          confirmation_sent_at: string | null
          contribution_terms_version: string | null
          contributor_email: string
          created_at: string
          decided_at: string | null
          email_verification_expires_at: string | null
          email_verification_token_hash: string | null
          email_verified_at: string | null
          id: string
          image_rights_accepted_at: string | null
          moderation_comment: string | null
          payload: Json
          privacy_notice_version: string | null
          public_pseudonym: string | null
          recognizable_people_confirmed_at: string | null
          state: Database["public"]["Enums"]["proposal_state"]
          submitted_at: string | null
          tracking_id: string
          updated_at: string
          upload_secret_hash: string | null
          owner_released_at: string | null
          owner_user_id: string | null
        }
        Insert: {
          charter_version?: string | null
          confirmation_sent_at?: string | null
          contribution_terms_version?: string | null
          contributor_email: string
          created_at?: string
          decided_at?: string | null
          email_verification_expires_at?: string | null
          email_verification_token_hash?: string | null
          email_verified_at?: string | null
          id?: string
          image_rights_accepted_at?: string | null
          moderation_comment?: string | null
          payload?: Json
          privacy_notice_version?: string | null
          public_pseudonym?: string | null
          recognizable_people_confirmed_at?: string | null
          state?: Database["public"]["Enums"]["proposal_state"]
          submitted_at?: string | null
          tracking_id?: string
          updated_at?: string
          upload_secret_hash?: string | null
          owner_released_at?: string | null
          owner_user_id?: string | null
        }
        Update: {
          charter_version?: string | null
          confirmation_sent_at?: string | null
          contribution_terms_version?: string | null
          contributor_email?: string
          created_at?: string
          decided_at?: string | null
          email_verification_expires_at?: string | null
          email_verification_token_hash?: string | null
          email_verified_at?: string | null
          id?: string
          image_rights_accepted_at?: string | null
          moderation_comment?: string | null
          payload?: Json
          privacy_notice_version?: string | null
          public_pseudonym?: string | null
          recognizable_people_confirmed_at?: string | null
          state?: Database["public"]["Enums"]["proposal_state"]
          submitted_at?: string | null
          tracking_id?: string
          updated_at?: string
          upload_secret_hash?: string | null
          owner_released_at?: string | null
          owner_user_id?: string | null
        }
        Relationships: []
      }
      reports: {
        Row: {
          comment: string
          created_at: string
          decision: string | null
          handled_at: string | null
          handled_by: string | null
          id: string
          internal_note: string | null
          priority: Database["public"]["Enums"]["report_priority"]
          reason: Database["public"]["Enums"]["report_reason"]
          reporter_email: string | null
          spot_id: string
          state: Database["public"]["Enums"]["report_state"]
          updated_at: string
        }
        Insert: {
          comment: string
          created_at?: string
          decision?: string | null
          handled_at?: string | null
          handled_by?: string | null
          id?: string
          internal_note?: string | null
          priority?: Database["public"]["Enums"]["report_priority"]
          reason: Database["public"]["Enums"]["report_reason"]
          reporter_email?: string | null
          spot_id: string
          state?: Database["public"]["Enums"]["report_state"]
          updated_at?: string
        }
        Update: {
          comment?: string
          created_at?: string
          decision?: string | null
          handled_at?: string | null
          handled_by?: string | null
          id?: string
          internal_note?: string | null
          priority?: Database["public"]["Enums"]["report_priority"]
          reason?: Database["public"]["Enums"]["report_reason"]
          reporter_email?: string | null
          spot_id?: string
          state?: Database["public"]["Enums"]["report_state"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "reports_spot_id_fkey"
            columns: ["spot_id"]
            isOneToOne: false
            referencedRelation: "spots"
            referencedColumns: ["id"]
          },
        ]
      }
      spot_categories: {
        Row: {
          category_id: string
          spot_id: string
        }
        Insert: {
          category_id: string
          spot_id: string
        }
        Update: {
          category_id?: string
          spot_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "spot_categories_category_id_fkey"
            columns: ["category_id"]
            isOneToOne: false
            referencedRelation: "categories"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "spot_categories_spot_id_fkey"
            columns: ["spot_id"]
            isOneToOne: false
            referencedRelation: "spots"
            referencedColumns: ["id"]
          },
        ]
      }
      spot_photos: {
        Row: {
          alt_text: string | null
          created_at: string
          credit: string | null
          display_order: number
          id: string
          metadata_stripped_at: string | null
          moderation_state: Database["public"]["Enums"]["photo_moderation_state"]
          original_object_path: string
          public_url: string | null
          published_object_path: string | null
          removed_at: string | null
          rights_declared: boolean
          spot_id: string
        }
        Insert: {
          alt_text?: string | null
          created_at?: string
          credit?: string | null
          display_order?: number
          id?: string
          metadata_stripped_at?: string | null
          moderation_state?: Database["public"]["Enums"]["photo_moderation_state"]
          original_object_path: string
          public_url?: string | null
          published_object_path?: string | null
          removed_at?: string | null
          rights_declared?: boolean
          spot_id: string
        }
        Update: {
          alt_text?: string | null
          created_at?: string
          credit?: string | null
          display_order?: number
          id?: string
          metadata_stripped_at?: string | null
          moderation_state?: Database["public"]["Enums"]["photo_moderation_state"]
          original_object_path?: string
          public_url?: string | null
          published_object_path?: string | null
          removed_at?: string | null
          rights_declared?: boolean
          spot_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "spot_photos_spot_id_fkey"
            columns: ["spot_id"]
            isOneToOne: false
            referencedRelation: "spots"
            referencedColumns: ["id"]
          },
        ]
      }
      spots: {
        Row: {
          access_level: Database["public"]["Enums"]["access_level"]
          address: string | null
          attendance: Database["public"]["Enums"]["attendance_level"]
          best_times: Database["public"]["Enums"]["best_time"][]
          created_at: string
          display_precision: Database["public"]["Enums"]["display_precision"]
          id: string
          last_verified_at: string
          last_verified_by: string | null
          light_orientation: string | null
          location: unknown
          location_status: Database["public"]["Enums"]["location_status"]
          municipality: string
          name: string
          parking: string
          postal_code: string
          publication_state: Database["public"]["Enums"]["spot_state"]
          search_radius_meters: number
          short_description: string
          slug: string
          surface_type: Database["public"]["Enums"]["surface_type"]
          updated_at: string
          walking_approach: string
          warnings: string[]
        }
        Insert: {
          access_level: Database["public"]["Enums"]["access_level"]
          address?: string | null
          attendance: Database["public"]["Enums"]["attendance_level"]
          best_times?: Database["public"]["Enums"]["best_time"][]
          created_at?: string
          display_precision?: Database["public"]["Enums"]["display_precision"]
          id?: string
          last_verified_at: string
          last_verified_by?: string | null
          light_orientation?: string | null
          location: unknown
          location_status: Database["public"]["Enums"]["location_status"]
          municipality: string
          name: string
          parking: string
          postal_code: string
          publication_state?: Database["public"]["Enums"]["spot_state"]
          search_radius_meters?: number
          short_description: string
          slug: string
          surface_type: Database["public"]["Enums"]["surface_type"]
          updated_at?: string
          walking_approach: string
          warnings?: string[]
        }
        Update: {
          access_level?: Database["public"]["Enums"]["access_level"]
          address?: string | null
          attendance?: Database["public"]["Enums"]["attendance_level"]
          best_times?: Database["public"]["Enums"]["best_time"][]
          created_at?: string
          display_precision?: Database["public"]["Enums"]["display_precision"]
          id?: string
          last_verified_at?: string
          last_verified_by?: string | null
          light_orientation?: string | null
          location?: unknown
          location_status?: Database["public"]["Enums"]["location_status"]
          municipality?: string
          name?: string
          parking?: string
          postal_code?: string
          publication_state?: Database["public"]["Enums"]["spot_state"]
          search_radius_meters?: number
          short_description?: string
          slug?: string
          surface_type?: Database["public"]["Enums"]["surface_type"]
          updated_at?: string
          walking_approach?: string
          warnings?: string[]
        }
        Relationships: []
      }
      user_favorite_spots: {
        Row: {
          created_at: string
          spot_id: string
          user_id: string
        }
        Insert: {
          created_at?: string
          spot_id: string
          user_id?: string
        }
        Update: {
          created_at?: string
          spot_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "user_favorite_spots_spot_id_fkey"
            columns: ["spot_id"]
            isOneToOne: false
            referencedRelation: "spots"
            referencedColumns: ["id"]
          },
        ]
      }
      user_notifications: {
        Row: {
          body: string
          created_at: string
          event_key: string
          id: string
          kind: string
          proposal_id: string | null
          read_at: string | null
          title: string
          user_id: string
          recipient_verified_at: string | null
        }
        Insert: {
          body: string
          created_at?: string
          event_key: string
          id?: string
          kind: string
          proposal_id?: string | null
          read_at?: string | null
          title: string
          user_id: string
          recipient_verified_at?: string | null
        }
        Update: {
          body?: string
          created_at?: string
          event_key?: string
          id?: string
          kind?: string
          proposal_id?: string | null
          read_at?: string | null
          title?: string
          user_id?: string
          recipient_verified_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "user_notifications_proposal_id_fkey"
            columns: ["proposal_id"]
            isOneToOne: false
            referencedRelation: "proposals"
            referencedColumns: ["id"]
          },
        ]
      }
      withdrawal_requests: {
        Row: {
          created_at: string
          decision: string | null
          description: string
          handled_at: string | null
          handled_by: string | null
          id: string
          internal_note: string | null
          kind: string
          proposal_tracking_id: string | null
          requester_email: string
          spot_id: string | null
          state: Database["public"]["Enums"]["report_state"]
          updated_at: string
        }
        Insert: {
          created_at?: string
          decision?: string | null
          description: string
          handled_at?: string | null
          handled_by?: string | null
          id?: string
          internal_note?: string | null
          kind: string
          proposal_tracking_id?: string | null
          requester_email: string
          spot_id?: string | null
          state?: Database["public"]["Enums"]["report_state"]
          updated_at?: string
        }
        Update: {
          created_at?: string
          decision?: string | null
          description?: string
          handled_at?: string | null
          handled_by?: string | null
          id?: string
          internal_note?: string | null
          kind?: string
          proposal_tracking_id?: string | null
          requester_email?: string
          spot_id?: string | null
          state?: Database["public"]["Enums"]["report_state"]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "withdrawal_requests_spot_id_fkey"
            columns: ["spot_id"]
            isOneToOne: false
            referencedRelation: "spots"
            referencedColumns: ["id"]
          },
        ]
      }
      photographer_photos: {
        Row: {
          created_at: string
          display_order: number
          id: string
          moderation_state: Database["public"]["Enums"]["photo_moderation_state"]
          moderation_version: number
          object_path: string
          photographer_id: string
          public_url: string
        }
        Insert: {
          created_at?: string
          display_order?: number
          id?: string
          moderation_state?: Database["public"]["Enums"]["photo_moderation_state"]
          moderation_version?: number
          object_path: string
          photographer_id: string
          public_url: string
        }
        Update: {
          created_at?: string
          display_order?: number
          id?: string
          moderation_state?: Database["public"]["Enums"]["photo_moderation_state"]
          moderation_version?: number
          object_path?: string
          photographer_id?: string
          public_url?: string
        }
        Relationships: [
          {
            foreignKeyName: "photographer_photos_photographer_id_fkey"
            columns: ["photographer_id"]
            isOneToOne: false
            referencedRelation: "photographers"
            referencedColumns: ["id"]
          },
        ]
      }
      photographer_reviews: {
        Row: {
          author_user_id: string | null
          comment: string
          created_at: string
          id: string
          internal_note: string | null
          moderation_state: Database["public"]["Enums"]["photo_moderation_state"]
          moderation_version: number
          photographer_id: string
          rating: number
          submission_key: string | null
          reviewer_email: string | null
          reviewer_name: string | null
        }
        Insert: {
          submission_key?: string | null
          author_user_id?: string | null
          comment: string
          created_at?: string
          id?: string
          internal_note?: string | null
          moderation_state?: Database["public"]["Enums"]["photo_moderation_state"]
          moderation_version?: number
          photographer_id: string
          rating: number
          reviewer_email?: string | null
          reviewer_name?: string | null
        }
        Update: {
          submission_key?: string | null
          author_user_id?: string | null
          comment?: string
          created_at?: string
          id?: string
          internal_note?: string | null
          moderation_state?: Database["public"]["Enums"]["photo_moderation_state"]
          moderation_version?: number
          photographer_id?: string
          rating?: number
          reviewer_email?: string | null
          reviewer_name?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "photographer_reviews_photographer_id_fkey"
            columns: ["photographer_id"]
            isOneToOne: false
            referencedRelation: "photographers"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          created_at: string
          display_name: string | null
          updated_at: string
          user_id: string
        }
        Insert: {
          created_at?: string
          display_name?: string | null
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          display_name?: string | null
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      photographers: {
        Row: {
          bio: string
          contact_email: string
          created_at: string
          decided_at: string | null
          id: string
          internal_note: string | null
          location_label: string | null
          name: string
          owner_user_id: string | null
          publication_state: Database["public"]["Enums"]["photographer_state"]
          slug: string
          socials: Json
          tagline: string
          updated_at: string
        }
        Insert: {
          bio: string
          contact_email: string
          created_at?: string
          decided_at?: string | null
          id?: string
          internal_note?: string | null
          location_label?: string | null
          name: string
          owner_user_id?: string | null
          publication_state?: Database["public"]["Enums"]["photographer_state"]
          slug: string
          socials?: Json
          tagline: string
          updated_at?: string
        }
        Update: {
          bio?: string
          contact_email?: string
          created_at?: string
          decided_at?: string | null
          id?: string
          internal_note?: string | null
          location_label?: string | null
          name?: string
          owner_user_id?: string | null
          publication_state?: Database["public"]["Enums"]["photographer_state"]
          slug?: string
          socials?: Json
          tagline?: string
          updated_at?: string
        }
        Relationships: []
      }
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      list_public_events: {
        Args: never
        Returns: { id: string; title: string; association_name: string; starts_at: string; ends_at: string; time_zone: string; municipality: string; latitude: number; longitude: number; server_now: string }[]
      }
      get_public_event: {
        Args: { p_event_id: string }
        Returns: { id: string; title: string; description: string; association_name: string; starts_at: string; ends_at: string; time_zone: string; municipality: string; postal_code: string | null; meeting_point: string | null; latitude: number; longitude: number; info_url: string | null; server_now: string }[]
      }
      request_association_access: {
        Args: { p_association_name: string; p_municipality: string; p_insee_code?: string; p_public_url?: string }
        Returns: { id: string; state: string; created_at: string }[]
      }
      list_my_association_requests: {
        Args: never
        Returns: { id: string; association_name: string; municipality: string; public_url: string | null; state: string; decision_reason: string | null; created_at: string; decided_at: string | null }[]
      }
      list_my_associations: {
        Args: never
        Returns: { association_id: string; name: string; municipality: string; joined_at: string }[]
      }
      list_my_events: {
        Args: never
        Returns: { id: string; association_id: string; association_name: string; title: string; starts_at: string; ends_at: string; time_zone: string; municipality: string; state: string; display_state: string; moderation_reason: string | null; version: number; updated_at: string; server_now: string }[]
      }
      get_my_event: {
        Args: { p_event_id: string }
        Returns: { id: string; association_id: string; association_name: string; title: string; description: string; starts_at: string; ends_at: string; time_zone: string; municipality: string; postal_code: string | null; insee_code: string | null; meeting_point: string | null; latitude: number; longitude: number; info_url: string | null; state: string; display_state: string; moderation_reason: string | null; version: number; updated_at: string; server_now: string }[]
      }
      save_my_event: {
        Args: { p_event_id: string | null; p_association_id: string | null; p_expected_version: number | null; p_request_key: string | null; p_title: string; p_description: string; p_starts_at: string; p_ends_at: string; p_municipality: string; p_postal_code: string | null; p_insee_code: string | null; p_meeting_point: string | null; p_latitude: number; p_longitude: number; p_info_url: string | null; p_submit: boolean }
        Returns: { outcome: string; event_id: string; state: string; version: number }[]
      }
      cancel_my_event: {
        Args: { p_event_id: string; p_expected_version: number }
        Returns: { outcome: string; state: string; version: number }[]
      }
      admin_count_association_queues: {
        Args: never
        Returns: { pending_requests: number; pending_events: number }[]
      }
      admin_list_association_requests: {
        Args: { p_state?: string }
        Returns: { id: string; association_name: string; municipality: string; public_url: string | null; state: string; requester_email: string | null; created_at: string; decided_at: string | null }[]
      }
      admin_get_association_request: {
        Args: { p_request_id: string }
        Returns: { id: string; association_name: string; municipality: string; insee_code: string | null; public_url: string | null; state: string; decision_reason: string | null; requester_email: string | null; requester_email_confirmed: boolean; requester_other_requests: number; association_id: string | null; created_at: string; decided_at: string | null }[]
      }
      admin_decide_association_request: {
        Args: { p_request_id: string; p_decision: string; p_reason?: string }
        Returns: { outcome: string; state: string; association_id: string | null }[]
      }
      admin_list_events: {
        Args: { p_state?: string }
        Returns: { id: string; title: string; association_name: string; municipality: string; starts_at: string; ends_at: string; state: string; display_state: string; submitted_at: string | null; updated_at: string; version: number }[]
      }
      admin_get_event: {
        Args: { p_event_id: string }
        Returns: { id: string; association_id: string; association_name: string; association_municipality: string; association_url: string | null; title: string; description: string; starts_at: string; ends_at: string; time_zone: string; municipality: string; postal_code: string | null; meeting_point: string | null; latitude: number; longitude: number; info_url: string | null; state: string; display_state: string; moderation_reason: string | null; version: number; submitted_at: string | null; published_at: string | null; decided_at: string | null; updated_at: string }[]
      }
      admin_decide_event: {
        Args: { p_event_id: string; p_decision: string; p_expected_version: number; p_reason?: string }
        Returns: { outcome: string; state: string; version: number }[]
      }
      add_my_photographer_photo: {
        Args: { p_object_path: string; p_public_url: string }
        Returns: string
      }
      admin_mobile_access: {
        Args: { p_action: string }
        Returns: string
      }
      admin_claim_proposal_decision: {
        Args: { p_expected_version?: string; p_proposal_id: string }
        Returns: Json
      }
      admin_release_proposal_decision: {
        Args: { p_claim_id: string }
        Returns: undefined
      }
      admin_delete_photographer: {
        Args: { p_photographer_id: string }
        Returns: string[]
      }
      admin_delete_photographer_review: {
        Args: { p_review_id: string }
        Returns: string
      }
      delete_my_photographer_profile_checked: {
        Args: { p_expected_version: string; p_photographer_id: string; p_request_key: string }
        Returns: {
          cleanup_state: string | null
          object_paths: string[]
          outcome: string
          photographer_slug: string | null
          replayed: boolean
        }[]
      }
      get_my_photographer_deletion_target: {
        Args: never
        Returns: {
          deletion_version: string
          photo_count: number
          photographer_id: string
          photographer_name: string
        }[]
      }
      list_my_photographer_reviews: {
        Args: { p_before_created_at?: string; p_before_id?: string; p_limit?: number }
        Returns: {
          comment: string
          created_at: string
          id: string
          moderation_state: string
          photographer_name: string
          photographer_public: boolean
          photographer_slug: string | null
          rating: number
          reviewer_name: string | null
        }[]
      }
      my_photographer_deletion_status: {
        Args: { p_expected_version: string; p_photographer_id: string; p_request_key: string }
        Returns: {
          cleanup_state: string | null
          object_paths: string[]
          photographer_slug: string | null
          result: string
        }[]
      }
      service_claim_photographer_cleanups: {
        Args: { p_lease_seconds?: number; p_limit?: number }
        Returns: {
          lease_token: string
          object_paths: string[]
          photographer_id: string
          request_key: string
        }[]
      }
      service_record_photographer_deletion_cleanup: {
        Args: { p_remaining_paths: string[]; p_request_key: string }
        Returns: string
      }
      delete_my_photographer_review: {
        Args: { p_review_id: string }
        Returns: { outcome: string; photographer_slug: string | null; was_public: boolean }[]
      }
      delete_my_photographer_profile: {
        Args: never
        Returns: string
      }
      am_i_admin: {
        Args: never
        Returns: boolean
      }
      claim_photographer_profiles: {
        Args: never
        Returns: number
      }
      attach_my_photographer_photo: {
        Args: { p_object_path: string }
        Returns: { moderation_state: string; outcome: string; photo_id: string }[]
      }
      reorder_my_photographer_photos: {
        Args: { p_expected_ids: string[]; p_ordered_ids: string[] }
        Returns: string
      }
      detach_my_photographer_photo: {
        Args: { p_photo_id: string }
        Returns: { object_path: string; outcome: string }[]
      }
      claim_photographer_cleanup: {
        Args: { p_lease_seconds?: number; p_request_key: string }
        Returns: {
          lease_token: string | null
          object_paths: string[]
          photographer_id: string | null
          status: string
        }[]
      }
      claim_my_photographer_profile: {
        Args: never
        Returns: string
      }
      complete_photographer_cleanup: {
        Args: {
          p_folder_empty: boolean
          p_lease_token: string
          p_remaining_paths: string[]
          p_request_key: string
        }
        Returns: string
      }
      create_my_photographer_profile: {
        Args: {
          p_bio: string
          p_location_label: string
          p_name: string
          p_socials: Json
          p_tagline: string
        }
        Returns: { outcome: string; photographer_id: string }[]
      }
      ensure_my_profile: {
        Args: { p_display_name?: string }
        Returns: string
      }
      get_my_photographer_review: {
        Args: { p_review_id: string }
        Returns: {
          comment: string
          created_at: string
          id: string
          moderation_state: string
          photographer_name: string
          photographer_public: boolean
          photographer_slug: string | null
          rating: number
          reviewer_name: string | null
        }[]
      }
      get_my_photographer_profile: {
        Args: never
        Returns: {
          bio: string
          id: string
          location_label: string | null
          name: string
          photos: Json
          publication_state: string
          slug: string
          socials: Json
          tagline: string
        }[]
      }
      remove_my_photographer_photo: {
        Args: { p_photo_id: string }
        Returns: string
      }
      update_my_photographer_profile: {
        Args: {
          p_bio: string
          p_location_label: string
          p_name: string
          p_socials: Json
          p_tagline: string
        }
        Returns: string
      }
      admin_review_photographer: {
        Args: { p_decision: string; p_internal_note: string; p_photographer_id: string }
        Returns: string
      }
      admin_decide_pending_photographer_review: {
        Args: { p_decision: string; p_review_id: string }
        Returns: { moderation_state: string; outcome: string; photographer_slug: string }[]
      }
      admin_review_photographer_review: {
        Args: { p_internal_note?: string; p_moderation_state: string; p_review_id: string }
        Returns: string
      }
      admin_set_photographer_photo_state: {
        Args: { p_moderation_state: string; p_photo_id: string }
        Returns: string
      }
      admin_delete_photographer_checked: {
        Args: { p_expected_version: string; p_photographer_id: string; p_request_key: string }
        Returns: {
          cleanup_state: string | null
          object_paths: string[]
          outcome: string
          photographer_slug: string | null
          replayed: boolean
        }[]
      }
      admin_moderate_photographer_photo: {
        Args: {
          p_expected_version: number
          p_photo_id: string
          p_photographer_id: string
          p_state: string
        }
        Returns: { current_state: string; current_version: number; outcome: string }[]
      }
      admin_photographer_deletion_status: {
        Args: { p_expected_version: string; p_photographer_id: string; p_request_key: string }
        Returns: {
          cleanup_state: string | null
          object_paths: string[]
          photographer_slug: string | null
          result: string
        }[]
      }
      admin_photographer_version: {
        Args: { p_photographer_id: string }
        Returns: string
      }
      admin_record_photographer_deletion_cleanup: {
        Args: { p_remaining_paths: string[]; p_request_key: string }
        Returns: string
      }
      admin_update_spot_checked: {
        Args: {
          p_spot_id: string
          p_expected_updated_at: string
          p_name: string
          p_address: string
          p_latitude: number
          p_longitude: number
          p_municipality: string
          p_postal_code: string
          p_short_description: string
          p_category_slugs: string[]
          p_best_times: string[]
          p_light_orientation: string
          p_access_level: string
          p_parking: string
          p_walking_approach: string
          p_surface_type: string
          p_attendance: string
          p_location_status: string
          p_display_precision: string
          p_warnings: string[]
          p_mark_verified?: boolean
        }
        Returns: { outcome: string; current_version: string; spot_slug: string }[]
      }
      admin_create_spot_once: {
        Args: {
          p_request_key: string
          p_name: string
          p_slug: string
          p_address: string
          p_latitude: number
          p_longitude: number
          p_municipality: string
          p_postal_code: string
          p_short_description: string
          p_category_slug: string
          p_best_time: string
          p_access_level: string
          p_parking: string
          p_walking_approach: string
          p_surface_type: string
          p_attendance: string
          p_location_status: string
          p_display_precision: string
          p_warnings?: string[]
        }
        Returns: { outcome: string; spot_id: string; spot_slug: string }[]
      }
      admin_delete_spot_checked: {
        Args: { p_spot_id: string; p_expected_updated_at: string; p_request_key: string }
        Returns: {
          outcome: string
          replayed: boolean
          spot_slug: string | null
          original_paths: string[]
          published_paths: string[]
          cleanup_state: string | null
        }[]
      }
      admin_spot_deletion_status: {
        Args: { p_spot_id: string; p_expected_updated_at: string; p_request_key: string }
        Returns: {
          result: string
          spot_slug: string | null
          original_paths: string[]
          published_paths: string[]
          cleanup_state: string | null
        }[]
      }
      admin_record_spot_deletion_cleanup: {
        Args: { p_request_key: string; p_remaining_original: string[]; p_remaining_published: string[] }
        Returns: string
      }
      admin_set_spot_visibility: {
        Args: {
          p_expected_updated_at: string
          p_note: string
          p_spot_id: string
          p_state: string
        }
        Returns: {
          current_state: string
          current_version: string
          outcome: string
          spot_slug: string
        }[]
      }
      admin_set_photographer_review_visibility: {
        Args: { p_expected_version: number; p_review_id: string; p_state: string }
        Returns: {
          current_state: string
          current_version: number
          outcome: string
          photographer_slug: string | null
        }[]
      }
      list_my_proposals: {
        Args: { p_limit?: number }
        Returns: {
          contributor_email: string
          spot_name: string
          submitted_at: string
          tracking_id: string
        }[]
      }
      admin_set_photographer_visibility: {
        Args: { p_expected_updated_at: string; p_photographer_id: string; p_state: string }
        Returns: {
          current_state: string
          current_version: string
          outcome: string
          photographer_slug: string
        }[]
      }
      admin_set_photographer_state: {
        Args: { p_photographer_id: string; p_state: string }
        Returns: string
      }
      attach_photographer_photo: {
        Args: { p_display_order: number; p_object_path: string; p_photographer_id: string; p_public_url: string }
        Returns: string
      }
      create_public_photographer: {
        Args: {
          p_bio: string
          p_email: string
          p_location_label: string
          p_name: string
          p_socials: Json
          p_tagline: string
          p_website?: string
        }
        Returns: string
      }
      create_public_photographer_review: {
        Args: {
          p_comment: string
          p_photographer_id: string
          p_rating: number
          p_reviewer_email: string
          p_reviewer_name: string
          p_website?: string
        }
        Returns: string
      }
      list_public_photographer_reviews: {
        Args: { p_photographer_id: string }
        Returns: { comment: string; created_at: string; id: string; rating: number; reviewer_name: string | null }[]
      }
      create_my_photographer_review: {
        Args: {
          p_comment: string
          p_photographer_id: string
          p_rating: number
          p_reviewer_name: string
          p_submission_key: string
        }
        Returns: { outcome: string; review_id: string }[]
      }
      get_public_photographer_review_summary: {
        Args: { p_slug: string }
        Returns: { average_rating: number; review_count: number }[]
      }
      list_public_photographer_reviews_page: {
        Args: {
          p_before_created_at?: string
          p_before_id?: string
          p_limit?: number
          p_slug: string
        }
        Returns: {
          comment: string
          created_at: string
          id: string
          rating: number
          reviewer_name: string
        }[]
      }
      get_public_photographer: {
        Args: { p_slug: string }
        Returns: {
          bio: string
          cover_image_url: string
          id: string
          is_mine: boolean
          location_label: string
          name: string
          photo_urls: string[]
          slug: string
          socials: Json
          tagline: string
        }[]
      }
      list_public_photographer_locations: {
        Args: never
        Returns: { location_label: string; photographer_count: number }[]
      }
      list_public_photographers_page: {
        Args: {
          p_after_id?: string
          p_after_name?: string
          p_limit?: number
          p_location?: string
          p_query?: string
        }
        Returns: {
          cover_image_url: string
          id: string
          location_label: string
          name: string
          slug: string
          tagline: string
        }[]
      }
      list_public_photographers: {
        Args: never
        Returns: {
          average_rating: number | null
          bio: string
          cover_image_url: string | null
          id: string
          location_label: string | null
          name: string
          photo_urls: string[]
          review_count: number
          slug: string
          socials: Json
          tagline: string
        }[]
      }
      abandon_public_proposal: {
        Args: { p_proposal_id: string; p_upload_secret: string }
        Returns: boolean
      }
      lookup_proposal_statuses: {
        Args: { p_client_key: string; p_items: Json }
        Returns: {
          request_message: string | null
          requested_at: string | null
          status: string
          tracking_id: string
          updated_at: string | null
        }[]
      }
      admin_request_proposal_changes: {
        Args: { p_internal_note?: string; p_proposal_id: string; p_public_message: string }
        Returns: string
      }
      reply_to_proposal_request: {
        Args: {
          p_client_key: string
          p_email: string
          p_idempotency_key: string
          p_response: string
          p_tracking_id: string
        }
        Returns: string
      }
      admin_change_spot_state: {
        Args: { p_next_state: string; p_note: string; p_spot_id: string }
        Returns: string
      }
      admin_create_spot: {
        Args: {
          p_access_level: string
          p_attendance: string
          p_best_time: string
          p_category_slug: string
          p_display_precision: string
          p_latitude: number
          p_location_status: string
          p_longitude: number
          p_municipality: string
          p_name: string
          p_parking: string
          p_postal_code: string
          p_short_description: string
          p_slug: string
          p_surface_type: string
          p_walking_approach: string
          p_warnings?: string[]
        }
        Returns: string
      }
      admin_delete_spot: {
        Args: { p_confirmation: string; p_spot_id: string }
        Returns: {
          deleted_slug: string
          original_paths: string[]
          published_paths: string[]
        }[]
      }
      admin_get_spot: {
        Args: { p_spot_id: string }
        Returns: {
          access_level: string
          attendance: string
          best_times: string[]
          categories: string[]
          display_precision: string
          id: string
          last_verified_at: string
          latitude: number
          light_orientation: string
          location_status: string
          longitude: number
          municipality: string
          name: string
          parking: string
          postal_code: string
          publication_state: string
          short_description: string
          slug: string
          surface_type: string
          updated_at: string
          walking_approach: string
          warnings: string[]
        }[]
      }
      admin_list_spots: {
        Args: never
        Returns: {
          categories: string[]
          display_precision: string
          id: string
          last_verified_at: string
          municipality: string
          name: string
          open_report_count: number
          postal_code: string
          publication_state: string
          slug: string
          updated_at: string
        }[]
      }
      admin_purge_expired_proposals: {
        Args: never
        Returns: Json
      }
      admin_refresh_review_due_spots: { Args: never; Returns: number }
      admin_review_proposal: {
        Args: {
          p_decision: string
          p_display_precision?: string
          p_internal_note: string
          p_proposal_id: string
          p_public_urls?: string[]
          p_published_paths?: string[]
          p_sensitive?: boolean
        }
        Returns: string
      }
      admin_review_report: {
        Args: {
          p_decision: string
          p_hide_spot?: boolean
          p_internal_note: string
          p_next_state: string
          p_report_id: string
        }
        Returns: string
      }
      admin_review_withdrawal_request: {
        Args: {
          p_decision: string
          p_hide_photo_id?: string | null
          p_hide_spot?: boolean
          p_internal_note: string
          p_next_state: string
          p_request_id: string
        }
        Returns: string
      }
      admin_set_spot_address: {
        Args: { p_address: string; p_spot_id: string }
        Returns: boolean
      }
      admin_add_spot_photo: {
        Args: {
          p_alt_text?: string
          p_object_path: string
          p_public_url: string
          p_spot_id: string
        }
        Returns: string
      }
      admin_delete_spot_photo: {
        Args: { p_photo_id: string }
        Returns: {
          original_path: string | null
          published_path: string | null
        }[]
      }
      admin_list_spot_photos: {
        Args: { p_spot_id: string }
        Returns: {
          alt_text: string | null
          credit: string | null
          display_order: number
          id: string
          moderation_state: string
          public_url: string | null
          published_object_path: string | null
        }[]
      }
      admin_reorder_spot_photos: {
        Args: { p_photo_ids: string[]; p_spot_id: string }
        Returns: number
      }
      admin_set_spot_photo_state: {
        Args: { p_moderation_state: string; p_photo_id: string }
        Returns: string
      }
      admin_update_spot: {
        Args: {
          p_access_level: string
          p_attendance: string
          p_best_times: string[]
          p_category_slugs: string[]
          p_display_precision: string
          p_latitude: number
          p_light_orientation: string
          p_location_status: string
          p_longitude: number
          p_mark_verified?: boolean
          p_municipality: string
          p_name: string
          p_parking: string
          p_postal_code: string
          p_short_description: string
          p_spot_id: string
          p_surface_type: string
          p_walking_approach: string
          p_warnings: string[]
        }
        Returns: string
      }
      attach_proposal_photo: {
        Args: {
          p_byte_size: number
          p_credit: string
          p_detected_mime_type: string
          p_display_order: number
          p_height: number
          p_original_path: string
          p_processed_path: string
          p_proposal_id: string
          p_upload_secret: string
          p_width: number
        }
        Returns: string
      }
      confirm_proposal_email: {
        Args: { p_token: string }
        Returns: {
          proposal_id: string
          tracking_id: string
        }[]
      }
      create_my_proposal: {
        Args: {
          p_charter_accepted: boolean
          p_email: string
          p_email_token_hash: string
          p_payload: Json
          p_people_confirmed: boolean
          p_privacy_accepted: boolean
          p_pseudonym: string
          p_rights_declared: boolean
          p_terms_accepted: boolean
          p_upload_secret_hash: string
        }
        Returns: {
          proposal_id: string
          tracking_id: string
        }[]
      }
      admin_get_proposal_contact: {
        Args: { p_proposal_id: string }
        Returns: { email: string | null; tracking_id: string }[]
      }
      admin_audit_legacy_notifications: {
        Args: Record<PropertyKey, never>
        Returns: {
          visible_verified: number
          hidden_unverified: number
          hidden_unverified_unread: number
          hidden_proposal_deleted: number
          push_closed: number
        }[]
      }
      get_my_proposal_statuses: {
        Args: { p_tracking_ids: string[] }
        Returns: {
          tracking_id: string
          status: string
          updated_at: string | null
          request_message: string | null
          requested_at: string | null
        }[]
      }
      reply_to_my_proposal_request: {
        Args: { p_tracking_id: string; p_response: string; p_idempotency_key: string }
        Returns: string
      }
      create_public_proposal: {
        Args: {
          p_charter_accepted: boolean
          p_email: string
          p_email_token_hash: string
          p_payload: Json
          p_people_confirmed: boolean
          p_privacy_accepted: boolean
          p_pseudonym: string
          p_rights_declared: boolean
          p_terms_accepted: boolean
          p_upload_secret_hash: string
        }
        Returns: {
          proposal_id: string
          tracking_id: string
        }[]
      }
      create_public_report: {
        Args: {
          p_comment: string
          p_email?: string
          p_reason: string
          p_spot_id: string
          p_website?: string
        }
        Returns: string
      }
      create_withdrawal_request: {
        Args: {
          p_description: string
          p_email: string
          p_kind: string
          p_spot_slug: string | null
          p_tracking_id: string | null
          p_website?: string
        }
        Returns: string
      }
      get_public_spot_unavailability: {
        Args: { p_slug: string }
        Returns: {
          name: string
          publication_state: string
        }[]
      }
      claim_push_deliveries: {
        Args: { p_notification_id: string }
        Returns: { expo_push_token: string; installation: string }[]
      }
      complete_push_deliveries: {
        Args: { p_notification_id: string; p_results: Json }
        Returns: number
      }
      disable_push_installation: {
        Args: { p_installation_id: string }
        Returns: boolean
      }
      get_my_notification: {
        Args: { p_notification_id: string }
        Returns: {
          body: string
          created_at: string
          id: string
          kind: string
          proposal_id: string
          read_at: string
          title: string
          tracking_id: string
        }[]
      }
      get_push_installation_state: {
        Args: { p_installation_id: string }
        Returns: string
      }
      register_push_installation: {
        Args: {
          p_expo_push_token: string
          p_installation_id: string
          p_platform: string
        }
        Returns: boolean
      }
      count_my_unread_notifications: { Args: never; Returns: number }
      list_my_notifications: {
        Args: {
          p_before_created_at?: string
          p_before_id?: string
          p_limit?: number
        }
        Returns: {
          body: string
          created_at: string
          id: string
          kind: string
          proposal_id: string
          read_at: string
          title: string
          tracking_id: string
        }[]
      }
      mark_all_my_notifications_read: { Args: never; Returns: number }
      mark_my_notification_read: {
        Args: { p_notification_id: string }
        Returns: boolean
      }
      list_public_spots: {
        Args: never
        Returns: {
          access_level: string
          attendance: string
          best_times: string[]
          categories: string[]
          cover_image_url: string
          display_precision: Database["public"]["Enums"]["display_precision"]
          id: string
          last_verified_at: string
          latitude: number
          light_orientation: string
          location_status: string
          longitude: number
          municipality: string
          name: string
          parking: string
          photo_urls: string[]
          postal_code: string
          short_description: string
          slug: string
          surface_type: string
          walking_approach: string
          warnings: string[]
        }[]
      }
      mark_proposal_confirmation_sent: {
        Args: { p_proposal_id: string; p_upload_secret: string }
        Returns: boolean
      }
      refresh_proposal_confirmation: {
        Args: {
          p_email: string
          p_email_token_hash: string
          p_tracking_id: string
        }
        Returns: string
      }
    }
    Enums: {
      access_level: "easy" | "intermediate" | "difficult"
      admin_role: "moderator" | "administrator"
      attendance_level: "quiet" | "variable" | "busy"
      best_time: "morning" | "day" | "golden_hour" | "sunset" | "night"
      display_precision: "exact" | "approximate" | "hidden"
      location_status:
        | "public"
        | "private_with_permission"
        | "to_confirm"
        | "sensitive"
      photo_moderation_state: "pending" | "approved" | "hidden" | "rejected"
      photographer_state: "pending" | "published" | "rejected" | "hidden"
      proposal_state:
        | "draft"
        | "email_pending"
        | "submitted"
        | "changes_requested"
        | "approved"
        | "rejected"
        | "duplicate"
        | "withdrawn"
      report_priority: "normal" | "high"
      report_reason:
        | "access_forbidden"
        | "immediate_danger"
        | "incorrect_information"
        | "image_or_identifiable_person"
        | "private_property_or_nuisance"
        | "duplicate"
        | "other"
      report_state: "open" | "in_review" | "resolved" | "dismissed"
      spot_state:
        | "published"
        | "hidden"
        | "sensitive"
        | "archived"
        | "review_due"
      surface_type: "asphalt" | "gravel" | "earth" | "mixed"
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
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never,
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
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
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
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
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
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never,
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
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never,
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
      access_level: ["easy", "intermediate", "difficult"],
      admin_role: ["moderator", "administrator"],
      attendance_level: ["quiet", "variable", "busy"],
      best_time: ["morning", "day", "golden_hour", "sunset", "night"],
      display_precision: ["exact", "approximate", "hidden"],
      location_status: [
        "public",
        "private_with_permission",
        "to_confirm",
        "sensitive",
      ],
      photo_moderation_state: ["pending", "approved", "hidden", "rejected"],
      photographer_state: ["pending", "published", "rejected", "hidden"],
      proposal_state: [
        "draft",
        "email_pending",
        "submitted",
        "changes_requested",
        "approved",
        "rejected",
        "duplicate",
        "withdrawn",
      ],
      report_priority: ["normal", "high"],
      report_reason: [
        "access_forbidden",
        "immediate_danger",
        "incorrect_information",
        "image_or_identifiable_person",
        "private_property_or_nuisance",
        "duplicate",
        "other",
      ],
      report_state: ["open", "in_review", "resolved", "dismissed"],
      spot_state: [
        "published",
        "hidden",
        "sensitive",
        "archived",
        "review_due",
      ],
      surface_type: ["asphalt", "gravel", "earth", "mixed"],
    },
  },
} as const
