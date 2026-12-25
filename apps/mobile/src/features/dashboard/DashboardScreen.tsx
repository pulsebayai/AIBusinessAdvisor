import {
  comparisonText,
  formatFigureDate,
  type AgeingGroup,
  type Dashboard,
  type Figure,
} from '@aiba/shared';
import { router } from 'expo-router';
import { useEffect, useRef, type ReactNode } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, InlineAlert, PageHeader, ScreenContainer, Text, space } from '../../ui';
import { freshnessLine } from '../today/labels';
import { useTodayHeader } from '../today/useTodayHeader';
import { AmountTable, type AmountRow } from './AmountTable';
import { FigureTile } from './FigureTile';
import { MonthBars } from './MonthBars';
import { useDashboard } from './useDashboard';

const text = copy.dashboard;

/** Classic dashboard (07): the standard figures, for checking against the books. Reads only what the server allows. */
export function DashboardScreen() {
  const today = useTodayHeader();
  const { header } = today;
  const mayRead = today.state === 'ready' && !!header && header.role !== 'sales_staff';
  const figures = useDashboard(mayRead ? header.businessId : null, today.lastSuccessAt);
  const goBack = useBackToToday();
  const titleRef = useRef<TextInstance>(null);

  // No business, or access removed (no rows for an owner or accountant): Today explains both.
  const leave = today.state === 'none' || today.state === 'denied' || (mayRead && figures.state === 'none');
  useEffect(() => {
    if (leave) router.replace('/');
  }, [leave]);
  if (leave) return null;

  const failed = today.state === 'error' || today.couldntRefresh || (mayRead && figures.state === 'error');
  const askOwner = today.state === 'ready' && !mayRead;
  const retry = () => {
    today.retry();
    figures.retry();
  };

  let body: ReactNode;
  if (failed) {
    body = (
      <>
        <InlineAlert variant="error" message={text.loadFailed} />
        <Button variant="primary" label={copy.buttons.tryAgain} onPress={retry} />
      </>
    );
  } else if (askOwner) {
    body = <Message>{text.askOwner}</Message>;
  } else if (figures.dashboard) {
    body = <Figures dashboard={figures.dashboard} />;
  } else {
    body = (
      <View accessibilityState={{ busy: true }} accessibilityLiveRegion="polite">
        <Text color="muted">{text.loading}</Text>
      </View>
    );
  }

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader
        title={text.title}
        titleRef={titleRef}
        onBack={goBack}
        freshness={
          today.state === 'ready' && header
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

const Note = ({ children }: { children: string }) => (
  <Text variant="secondary" color="muted">
    {children}
  </Text>
);

/** The whole screen's message, read out when it replaces the loading text. */
const Message = ({ children }: { children: string }) => (
  <View accessibilityLiveRegion="polite">
    <Text>{children}</Text>
  </View>
);

/** The margin line, shown under gross profit. */
function marginLine(margin: Figure): string {
  if (margin.status === 'hidden') return `${text.margin}: ${margin.text}`;
  return `${margin.value.toFixed(1).replace('-', '−')}% margin. ${comparisonText(margin.value, margin.comparison, 'percent')}`;
}

function supplierRows({ figures: f }: Dashboard): { rows: AmountRow[]; reasons: string[] } {
  const parts = [
    { label: text.overdue, figure: f.payables_overdue },
    { label: text.due7, figure: f.payables_due_7d },
    { label: text.noDueDate, figure: f.payables_no_due_date, onlyIfAny: true },
  ];
  const rows: AmountRow[] = [];
  const reasons = new Set<string>();
  for (const { label, figure, onlyIfAny } of parts) {
    if (figure.status === 'hidden') reasons.add(figure.text);
    else if (!onlyIfAny || figure.value !== 0) rows.push({ label, value: figure.value });
  }
  return { rows, reasons: [...reasons] };
}

function Figures({ dashboard }: { dashboard: Dashboard }) {
  const { figures: f, months, ageing, asOfDate, hiddenReason } = dashboard;
  if (hiddenReason) return <Message>{hiddenReason}</Message>;

  const date = asOfDate ? formatFigureDate(asOfDate) : null;
  const total = f.receivables_ageing;
  const ageLabel: Record<AgeingGroup, string> = text.ages;
  const ageRows: AmountRow[] = ageing
    .filter((g) => g.group !== 'no_due_date' || g.value !== 0)
    .map((g) => ({ label: ageLabel[g.group], value: g.value }));
  const suppliers = supplierRows(dashboard);
  const sales = f.net_sales_mtd;
  const usesAverage = Object.values(f).some((x) => x.status === 'ok' && x.comparison?.basis === 'prev_3m');

  return (
    <>
      {date ? <Note>{text.figuresTo(date.day)}</Note> : null}
      {usesAverage ? <Note>{text.averageNote}</Note> : null}

      <Section title={text.soFar(date?.month ?? text.thisMonth)}>
        <FigureTile label={text.sales} figure={f.net_sales_mtd} />
        <FigureTile label={text.purchases} figure={f.net_purchases_mtd} />
        <FigureTile
          label={text.grossProfit}
          figure={f.gross_profit_mtd}
          detail={marginLine(f.gross_margin_pct_mtd)}
          note={text.grossProfitNote}
        />
        <Note>{text.gstNote}</Note>
        <FigureTile label={text.moneyIn} figure={f.money_in_mtd} />
        <FigureTile label={text.moneyOut} figure={f.money_out_mtd} />
        <Note>{text.transfersNote}</Note>
      </Section>

      <Section title={text.balances}>
        <FigureTile label={text.cashBank} figure={f.cash_bank_balance} note={text.cashNote} />
        <FigureTile label={text.receivables} figure={f.receivables} />
        <FigureTile label={text.payables} figure={f.payables} />
      </Section>

      <Section title={text.monthlySales}>
        <Card>
          {months.length > 0 ? (
            <MonthBars months={months} />
          ) : (
            <Text>{sales.status === 'hidden' ? sales.text : text.notEnough}</Text>
          )}
        </Card>
      </Section>

      <Section title={text.customerBills}>
        <Card style={styles.table}>
          {total.status === 'ok' && ageRows.length > 0 ? (
            <>
              <AmountTable rows={[...ageRows, { label: text.totalBills, value: total.value, isTotal: true }]} />
              <Note>{text.customerNote}</Note>
            </>
          ) : (
            <Text>{total.status === 'hidden' ? total.text : text.unavailable}</Text>
          )}
        </Card>
      </Section>

      <Section title={text.supplierBills}>
        <Card style={styles.table}>
          {suppliers.reasons.map((reason) => (
            <Text key={reason}>{reason}</Text>
          ))}
          {suppliers.rows.length > 0 ? (
            <>
              <AmountTable rows={suppliers.rows} />
              <Note>{text.supplierNote}</Note>
            </>
          ) : null}
        </Card>
      </Section>
    </>
  );
}

const styles = StyleSheet.create({
  section: { gap: space.md },
  table: { gap: space.md },
});
