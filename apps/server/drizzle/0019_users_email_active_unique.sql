UPDATE `users` SET `email` = LOWER(`email`) WHERE `email` IS NOT NULL AND `email` <> LOWER(`email`);
--> statement-breakpoint
CREATE UNIQUE INDEX `users_email_active_uidx` ON `users` (`email`, `deleted_at`);
