ALTER TABLE `memos` ADD `location` json;
--> statement-breakpoint
ALTER TABLE `memos` ADD `location_name` varchar(200);
--> statement-breakpoint
ALTER TABLE `memos` ADD `location_city` varchar(100);
--> statement-breakpoint
ALTER TABLE `memos` ADD `location_lat` double;
--> statement-breakpoint
ALTER TABLE `memos` ADD `location_lng` double;
--> statement-breakpoint
CREATE INDEX `uid_location_coords_idx` ON `memos` (`uid`,`deleted_at`,`location_lat`,`location_lng`);
--> statement-breakpoint
CREATE INDEX `uid_location_city_idx` ON `memos` (`uid`,`deleted_at`,`location_city`);
