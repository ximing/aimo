/**
 * Device push registration.
 * Keep Android Push Kit V1 and HarmonyOS Push Kit V3 tokens in distinct namespaces.
 */

export type PushProvider = 'huawei' | 'harmonyos';

export class RegisterPushDeviceDto {
  /** Android uses `huawei`, native HarmonyOS uses `harmonyos`. */
  provider!: PushProvider;
  /** Huawei Push Kit device token. */
  token!: string;
  /** Replaced registration on this HarmonyOS installation, if a token rotated. */
  previousId?: string;
}

export class PushDeviceDto {
  /** Device row id. */
  id!: string;
  /** Push provider. */
  provider!: PushProvider;
}
