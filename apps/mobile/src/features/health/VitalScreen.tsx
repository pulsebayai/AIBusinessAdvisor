import { VITALS, formatFigureDate, type VitalDetail, type VitalKey } from '@aiba/shared';
import { router } from 'expo-router';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Pressable, StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, Chip, InlineAlert, PageHeader, ScreenContainer, Text, focusRing, radii, space, TOUCH_TARGET } from '../../ui';
import { freshnessLine } from '../today/labels';
import { useTodayHeader } from '../today/useTodayHeader';
import { Bars } from './Bars';
import { BusinessType } from './BusinessType';
import { Feedback } from './Feedback';
import { figureText, historyItems, limitText, rangeText, vitalName, whyText } from './healthText';
import { useVital } from './useVital';
import { RATING_LOOK } from './VitalTile';

const text = copy.health;
const page = text.page;

const isVital = (v: string): v is VitalKey => (VITALS as readonly string[]).includes(v);

/**
 * One vital's page (05b, `/health/<vital>`): the rating, what would change it, its history, the sector range, "Does
 * this rating feel right?" and the full rule. Same frame as the Classic dashboard. A vital that is not rated shows its
 * reason only (AC-10). The address holds only the vital's name; nothing is logged.
 */
export function VitalScreen({ vital }: { vital: string }) {
  const known = isVital(vital);
  const key: VitalKey = known ? vital : 'cash';
  const today = useTodayHeader();
  const { header } = today;
  const ready = today.state === 'ready' && !!header;
  const allowed = ready && header.role !== 'sales_staff';
  const shows = allowed && (header.freshnessStatus === 'fresh' || header.freshnessStatus === 'stale');
  const detail = useVital(known && shows ? header.businessId : null, key, today.lastSuccessAt);
  const goBack = useBackToToday();
  const titleRef = useRef<TextInstance>(null);

  // Unknown address, no business, access removed, sales staff, or the server gives nothing: Today explains.
  const leave =
    !known ||
    today.state === 'none' ||
    today.state === 'denied' ||
    (ready && !allowed) ||
    (shows && detail.state === 'none');
  useEffect(() => {
    if (leave) router.replace('/');
  }, [leave]);
  if (leave) return null;

  const failed = today.state === 'error' || today.couldntRefresh || (shows && detail.state === 'error');
  const retry = () => {
    today.retry();
    detail.retry();
  };

  let body: ReactNode;
  if (failed) {
    body = (
      <>
        <InlineAlert variant="error" message={page.loadFailed} />
        <Button variant="primary" label={copy.buttons.tryAgain} onPress={retry} />
      </>
    );
  } else if (ready && !shows) {
    const why = header.freshnessStatus === 'not_synced' ? text.why.waiting_for_tally : text.why.being_checked;
    body = <Message>{why}</Message>;
  } else if (detail.detail && ready) {
    body = <Rating detail={detail.detail} businessId={header.businessId} reload={detail.reload} />;
  } else {
    body = (
      <View accessibilityState={{ busy: true }} aria-busy accessibilityLiveRegion="polite">
        <Text color="muted">{page.loading}</Text>
      </View>
    );
  }

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader
        title={vitalName(key)}
        titleRef={titleRef}
        onBack={goBack}
        freshness={
          ready
            ? freshnessLine({
                status: header.freshnessStatus,
                asOf: header.asOf,
                now: new Date(),
                couldntRefresh: today.couldntRefresh,
                checks: today.checks,
              })
            : undefined
        }
      />
      {body}
    </ScreenContainer>
  );
}

const Message = ({ children }: { children: string }) => (
  <View accessibilityLiveRegion="polite">
    <Text>{children}</Text>
  </View>
);

const Note = ({ children }: { children: string }) => (
  <Text variant="secondary" color="muted">
    {children}
  </Text>
);

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <View style={styles.section}>
      <Text variant="cardTitle" accessibilityRole="header">
        {title}
      </Text>
      {children}
    </View>
  );
}

type RatingProps = { detail: VitalDetail; businessId: string; reload: () => Promise<boolean> };

/** The page body for a vital; only the reason when it is not rated. */
function Rating({ detail, businessId, reload }: RatingProps) {
  const { vital } = detail;
  const reason = whyText(vital.why);
  if (!vital.rating) return <Message>{reason}</Message>;

  const figure = figureText(vital.figure);
  const date = detail.asOf ? formatFigureDate(detail.asOf) : null;
  const items = historyItems(detail);
  const look = RATING_LOOK[vital.rating];

  return (
    <>
      <Card style={styles.stack}>
        <View style={styles.rating}>
          <Text variant="chip" color={look.color} aria-hidden importantForAccessibility="no" accessibilityElementsHidden>
            {look.glyph}
          </Text>
          <Chip variant={look.chip} label={text.ratings[vital.rating]} />
        </View>
        {figure ? (
          <View accessible accessibilityLabel={figure.spoken}>
            <Text variant="hero">{figure.shown}</Text>
          </View>
        ) : null}
        {vital.key === 'cash' ? <Note>{text.fromBooks}</Note> : null}
        <Text>{reason}</Text>
        <Text variant="cardTitle">{text.totalPoints(vital.points ?? 0, detail.maxPoints)}</Text>
        {date ? <Note>{page.figuresTo(date.day)}</Note> : null}
        {detail.provisional ? <Note>{text.provisional}</Note> : null}
        {vital.key === 'cash' ? <Note>{page.cashNote}</Note> : null}
      </Card>

      {detail.limits.length > 0 ? (
        <Section title={page.changeIt}>
          <Card style={styles.stack}>
            {detail.limits.map((l) => (
              <Text key={`${l.test}-${l.rating}`}>{limitText(l)}</Text>
            ))}
          </Card>
        </Section>
      ) : null}

      <Section title={page.history}>
        <Card>{items.length >= 2 ? <Bars items={items} /> : <Text>{page.fewMonths}</Text>}</Card>
      </Section>

      <Section title={page.range}>
        <Card style={styles.stack}>
          <Range detail={detail} />
          {vital.key !== 'cash' ? <BusinessType detail={detail} businessId={businessId} onChanged={reload} /> : null}
        </Card>
      </Section>

      <Card>
        <Feedback detail={detail} businessId={businessId} onChanged={reload} />
      </Card>

      {detail.rule ? <FullRule rule={detail.rule} /> : null}
    </>
  );
}

/** The sector range, shown only as information (AC-12), or why there is none. */
function Range({ detail }: { detail: VitalDetail }) {
  const { range, businessType } = detail;
  if (detail.vital.key === 'cash') return <Text>{page.noCashRange}</Text>;
  if (businessType === 'distributor_retailer') return <Text>{page.noBothRange}</Text>;
  if (!range) return <Text>{page.noRange}</Text>;
  return (
    <>
      <Text variant="cardTitle">{rangeText(range, businessType)}</Text>
      <Note>{page.source(range.source)}</Note>
      <Note>{page.period(range.sourcePeriod)}</Note>
      <Note>{page.confidence[range.confidence]}</Note>
      <Note>{range.basisNote}</Note>
      <Text>{page.rangeInfo}</Text>
    </>
  );
}

/** "Full rule", closed until asked for: the text the accountant reviews. */
function FullRule({ rule }: { rule: string }) {
  const [open, setOpen] = useState(false);
  const [focused, setFocused] = useState(false);
  return (
    <View style={styles.section}>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={page.fullRule}
        accessibilityState={{ expanded: open }}
        aria-expanded={open}
        onPress={() => setOpen((o) => !o)}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
        style={[styles.toggle, focused && focusRing]}
      >
        <Text variant="cardTitle" color="blue" style={styles.toggleLabel}>
          {page.fullRule}
        </Text>
        <Text variant="cardTitle" color="blue" aria-hidden importantForAccessibility="no" accessibilityElementsHidden>
          {open ? '▴' : '▾'}
        </Text>
      </Pressable>
      {open ? (
        <Card>
          <Text>{rule}</Text>
        </Card>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  section: { gap: space.md },
  stack: { gap: space.sm },
  rating: { flexDirection: 'row', flexWrap: 'wrap', alignItems: 'center', gap: space.xs },
  toggle: {
    minHeight: TOUCH_TARGET,
    flexDirection: 'row',
    alignItems: 'center',
    gap: space.sm,
    alignSelf: 'flex-start',
    paddingHorizontal: space.xs,
    borderRadius: radii.control,
  },
  toggleLabel: { flexShrink: 1 },
});
