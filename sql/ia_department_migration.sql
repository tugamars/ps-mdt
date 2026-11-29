-- Run once on existing databases before deploying the IA update.
-- Existing complaints retain a NULL department until manually backfilled.
ALTER TABLE `mdt_ia_complaints`
  ADD COLUMN `department` varchar(64) DEFAULT NULL,
  ADD COLUMN `officer_citizenid` varchar(50) DEFAULT NULL,
  ADD KEY `ia_department_created` (`department`, `created_at`, `id`),
  ADD KEY `ia_department_officer` (`department`, `officer_citizenid`);
