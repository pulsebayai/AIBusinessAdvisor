// @aiba/shared — shared types for the app and backend.
export type { Database, Json } from './database.types';
export { formatAsOf, formatDay } from './formatAsOf';
export {
  toConsentText,
  toDataConnection,
  type ConsentState,
  type ConsentText,
  type ConsentTextRow,
  type DataConnection,
  type DataConnectionRow,
} from './connection';
export {
  toTodayHeader,
  type FreshnessStatus,
  type MemberRole,
  type TodayHeader,
  type TodayHeaderRow,
} from './today';
export { toTodayChecks, type TodayChecks, type TodayChecksRow } from './todayChecks';
export { formatRupees } from './formatRupees';
export {
  AGEING_GROUPS,
  DASHBOARD_CODES,
  comparisonText,
  formatFigureDate,
  reasonText,
  toDashboard,
  type AgeingGroup,
  type Comparison,
  type ComparisonBasis,
  type Dashboard,
  type DashboardCode,
  type DashboardRow,
  type Figure,
} from './dashboard';
export {
  HEALTH_METHOD,
  VITALS,
  toHealth,
  type Health,
  type HealthBand,
  type HealthBasis,
  type HealthPace,
  type HealthScoreRow,
  type HealthVitalRow,
  type NotRatedCode,
  type Vital,
  type VitalKey,
  type VitalRating,
  type Why,
} from './health';
export {
  BUSINESS_TYPES,
  FEEDBACK_ANSWERS,
  toVitalDetail,
  type BusinessType,
  type FeedbackAnswer,
  type Limit,
  type LimitTest,
  type SectorRange,
  type VitalDetail,
} from './healthDetail';
export {
  ACTION_TYPES,
  toActions,
  toEntries,
  toWhy,
  weekDays,
  type Action,
  type ActionComparison,
  type ActionKind,
  type ActionReason,
  type ActionRow,
  type Actions,
  type ActionStatus,
  type ActionType,
  type AnswerHow,
  type Entry,
  type WhyRow,
  type WhyRows,
} from './actions';
export { toTasks, type Task, type TaskGroup, type TaskGroupKey, type Tasks } from './tasks';
export {
  INSIGHT_CODES,
  toInsights,
  type Insight,
  type InsightBasis,
  type InsightCode,
  type InsightKind,
  type InsightRow,
  type Insights,
  type InsightVital,
} from './insights';
