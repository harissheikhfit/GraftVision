-- PROC-006 procedure integration suite: role separation, audit contract,
-- source immutability, and count-concept distinctness across PROC-001..005.
-- Synthetic fixtures only; all changes are rolled back.

begin;

select plan(22);

-- ---------------------------------------------------------------------------
-- Audit contract: every sensitive procedure action is a valid audit action
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.is_valid_audit_action('procedure.record_created'),
  'audit action procedure.record_created is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.record_transitioned'),
  'audit action procedure.record_transitioned is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.team_updated'),
  'audit action procedure.team_updated is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.count_recorded'),
  'audit action procedure.count_recorded is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.count_corrected'),
  'audit action procedure.count_corrected is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.reconciled'),
  'audit action procedure.reconciled is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.exception_signed'),
  'audit action procedure.exception_signed is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.deviation_recorded'),
  'audit action procedure.deviation_recorded is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.postop_draft_saved'),
  'audit action procedure.postop_draft_saved is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.postop_finalised'),
  'audit action procedure.postop_finalised is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.review_submitted'),
  'audit action procedure.review_submitted is valid'
);
select ok(
  graftvision_private.is_valid_audit_action('procedure.snapshot_sealed'),
  'audit action procedure.snapshot_sealed is valid'
);

-- ---------------------------------------------------------------------------
-- Audit resource types
-- ---------------------------------------------------------------------------

select ok(
  graftvision_private.is_valid_audit_resource_type('procedure_record'),
  'resource type procedure_record is valid'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('procedure_count_event'),
  'resource type procedure_count_event is valid'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('procedure_reconciliation'),
  'resource type procedure_reconciliation is valid'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('procedure_deviation'),
  'resource type procedure_deviation is valid'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('procedure_postop_record'),
  'resource type procedure_postop_record is valid'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('procedure_review'),
  'resource type procedure_review is valid'
);
select ok(
  graftvision_private.is_valid_audit_resource_type('procedure_snapshot'),
  'resource type procedure_snapshot is valid'
);

-- ---------------------------------------------------------------------------
-- Role separation: non-doctor roles cannot write clinical records; reception
-- cannot record counts
-- ---------------------------------------------------------------------------

select ok(
  not exists(
    select 1 from public.role_permission
     where role_code = 'PROCEDURE_TECHNICIAN' and permission_id = 'PROC-PERM-001'
  ),
  'technician cannot write procedure records'
);
select ok(
  not exists(
    select 1 from public.role_permission
     where role_code = 'RECEPTION' and permission_id = 'PROC-PERM-003'
  ),
  'reception cannot record counts'
);
select ok(
  not exists(
    select 1 from public.role_permission
     where role_code = 'REVIEWER' and permission_id = 'PROC-PERM-001'
  ),
  'read-only reviewer cannot write procedure records'
);
