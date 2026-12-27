export interface SettlementBreakdown { gross: number; feeBps: number; fee: number; net: number }
export type SettlementState = 'held' | 'release_requested' | 'released' | 'refund_pending' | 'refunded' | 'disputed' | 'failed';
const transitions: Record<SettlementState, SettlementState[]> = {
  held: ['release_requested','refund_pending','disputed'],
  release_requested: ['released','refund_pending','disputed','failed'],
  released: ['refund_pending','disputed'],
  refund_pending: ['refunded','failed','disputed'],
  refunded: [], disputed: ['held','release_requested','refund_pending','refunded'], failed: ['release_requested','refund_pending','disputed'],
};
export const settlementBreakdown = (gross: number, feeBps: number): SettlementBreakdown => {
  if (!Number.isSafeInteger(gross) || gross <= 0) throw new Error('bad_gross');
  if (!Number.isInteger(feeBps) || feeBps < 0 || feeBps > 3000) throw new Error('bad_fee');
  const fee = Math.floor(gross * feeBps / 10000);
  return { gross, feeBps, fee, net: gross - fee };
};
export const canTransitionSettlement = (from: SettlementState, to: SettlementState) => transitions[from]?.includes(to) ?? false;
export const deliveryReviewReadyAt = (scannedAt: number) => scannedAt + 5000;
export const isDeliveryReviewReady = (scannedAt: number, now: number) => Number.isFinite(scannedAt) && now >= deliveryReviewReadyAt(scannedAt);
export const rankStore = (average: number, reviewCount: number, verifiedCount: number, minReviews = 3) => {
  if (![average, reviewCount, verifiedCount, minReviews].every(Number.isFinite) || average < 0 || average > 5 || reviewCount < 0 || verifiedCount < 0 || minReviews < 1) throw new Error('bad_rating');
  // Bayesian shrinkage prevents a single five-star review from outranking established stores.
  const priorMean = 3.5; const priorWeight = minReviews;
  return (average * reviewCount + priorMean * priorWeight) / (reviewCount + priorWeight) + Math.min(verifiedCount, reviewCount) / Math.max(reviewCount, 1) * 0.05;
};
