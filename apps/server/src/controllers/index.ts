/* eslint-disable import/order */
import { AIV1Controller } from './v1/ai.controller.js';
import { ASRV1Controller } from './v1/asr.controller.js';
import { AttachmentBAController } from './v1/attachment.ba.controller.js';
import { AttachmentV1Controller } from './v1/attachment.controller.js';
import { AuthV1Controller } from './v1/auth.controller.js';
import { OidcV1Controller } from './v1/oidc.controller.js';
import { CategoryV1Controller } from './v1/category.controller.js';
import { DebugBAController } from './v1/debug.ba.controller.js';
import { ExploreController } from './v1/explore.controller.js';
import { InsightsController } from './v1/insights.controller.js';
import { LocationV1Controller } from './v1/location.controller.js';
import { MemoBAController } from './v1/memo.ba.controller.js';
import { MemoV1Controller } from './v1/memo.controller.js';
import { OcrV1Controller } from './v1/ocr.controller.js';
import { PushDeviceV1Controller } from './v1/push-device.controller.js';
import { PushRuleV1Controller } from './v1/push-rule.controller.js';
import { ReviewController } from './v1/review.controller.js';
import { NotificationController } from './v1/notification.controller.js';
import { SpacedRepetitionController } from './v1/spaced-repetition.controller.js';
import { TagV1Controller } from './v1/tag.controller.js';
import { UserV1Controller } from './v1/user.controller.js';
import { UserFeatureConfigController } from './v1/user-feature-config.controller.js';
import { UserModelController } from './v1/user-model.controller.js';
import { UserTokenController } from './v1/user-token.controller.js';
import { SystemController } from './v1/system.controller.js';
import { TrashController } from './v1/trash.controller.js';
import { StaticController } from './static.controller.js';

// Note: StaticController import should stay last to avoid catching API routes
export const controllers = [
  MemoBAController,
  MemoV1Controller,
  LocationV1Controller,
  InsightsController,
  AuthV1Controller,
  OidcV1Controller,
  UserV1Controller,
  UserModelController,
  UserFeatureConfigController,
  UserTokenController,
  CategoryV1Controller,
  DebugBAController,
  TagV1Controller,
  AttachmentBAController,
  AttachmentV1Controller,
  ASRV1Controller,
  OcrV1Controller,
  ExploreController,
  AIV1Controller,
  PushRuleV1Controller,
  PushDeviceV1Controller,
  ReviewController,
  NotificationController,
  SpacedRepetitionController,
  SystemController,
  TrashController,
  StaticController,
];
