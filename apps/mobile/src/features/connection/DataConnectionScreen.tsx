import { formatAsOf, formatDay } from '@aiba/shared';
import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, InlineAlert, PageHeader, ScreenContainer, Text, space } from '../../ui';
import { supportContact, withdrawConsent, type Business, type Figures } from './api';
import { ProblemCard } from './ProblemCard';
import { problemCards } from './problems';
import { connectionRows } from './rows';
import { useConnection } from './useConnection';
import { WithdrawSheet } from './WithdrawSheet';

const c = copy.connection;

/** Data connection (04b): what we read from Tally, what to fix, and which figures are on. */
export function DataConnectionScreen() {
  const goToday = useBackToToday();
  const { agreed } = useLocalSearchParams<{ agreed?: string }>();
  const { result, reload, retry } = useConnection();
  const titleRef = useRef<TextInstance>(null);

  useEffect(() => {
    if (result.state === 'none') goToday();
  }, [result.state, goToday]);

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader title={c.title} titleRef={titleRef} onBack={goToday} />
      <Text color="muted">{c.readOnly}</Text>
      {result.state === 'loading' ? (
        <View accessibilityState={{ busy: true }}>
          <Text color="muted">{copy.loading.generic}</Text>
        </View>
      ) : null}
      {result.state === 'error' ? (
        <>
          <InlineAlert variant="error" message={c.loadFailed} />
          <Button variant="primary" label={copy.buttons.tryAgain} onPress={retry} />
        </>
      ) : null}
      {result.state === 'ready' && result.business.connection.consentState === 'given' && result.business.connection.linked ? (
        <>
          {agreed ? <InlineAlert variant="success" message={c.thanks} /> : null}
          <TallyCard business={result.business} onWithdrawn={reload} />
          {result.figures ? (
            <FiguresPart figures={result.figures} />
          ) : (
            <Text>{c.askOwnerDetails(result.business.name)}</Text>
          )}
        </>
      ) : result.state === 'ready' ? (
        <NoConsent business={result.business} />
      ) : null}
    </ScreenContainer>
  );
}

function TallyCard({ business, onWithdrawn }: { business: Business; onWithdrawn: () => Promise<void> }) {
  const [open, setOpen] = useState(false);
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);
  const { connection } = business;

  const withdraw = async () => {
    setSaving(true);
    setFailed(false);
    try {
      await withdrawConsent(business.id);
    } catch {
      setSaving(false);
      setFailed(true);
      return;
    }
    await onWithdrawn(); // replaces this card, whatever the answer
  };

  return (
    <Card style={styles.card}>
      <Text variant="cardTitle" accessibilityRole="header">
        {business.name}
      </Text>
      <Text>
        {connection.lastTallySync
          ? c.lastSync(formatAsOf(connection.lastTallySync, new Date()).text)
          : c.neverSynced}
      </Text>
      {connection.agreedAt ? (
        <Text color="muted">
          {(connection.canManage ? c.agreedOn : c.agreedOnOther)(formatDay(connection.agreedAt))}
        </Text>
      ) : null}
      {connection.canManage ? (
        <>
          <Button
            variant="ghost"
            label={c.buttons.withdraw}
            onPress={() => {
              setFailed(false);
              setOpen(true);
            }}
          />
          <WithdrawSheet
            open={open}
            business={business.name}
            contact={supportContact()}
            saving={saving}
            failed={failed}
            onKeep={() => setOpen(false)}
            onWithdraw={() => void withdraw()}
          />
        </>
      ) : null}
    </Card>
  );
}

function FiguresPart({ figures }: { figures: Figures }) {
  const cards = problemCards({ ...figures, now: new Date() });
  const { rows, duplicates } = connectionRows(figures);
  return (
    <>
      <Text variant="cardTitle" accessibilityRole="header">
        {c.next}
      </Text>
      {cards.length === 0 ? <Text>{c.nothingToFix}</Text> : null}
      {cards.map((card) => (
        <ProblemCard key={card.key} card={card} />
      ))}
      {cards.some((card) => card.who === 'owner') ? <Text color="muted">{c.checkAgain}</Text> : null}
      <Text variant="cardTitle" accessibilityRole="header">
        {c.figures}
      </Text>
      <Card style={styles.rows}>
        {rows.map((row) => (
          <View
            key={row.key}
            accessible
            role="group"
            accessibilityLabel={`${row.title}: ${row.word}. ${row.line}`}
            style={styles.row}
          >
            <View style={styles.rowTop}>
              <Text variant="body" style={styles.rowTitle}>
                {row.title}
              </Text>
              <Text variant="secondary" aria-hidden>
                {row.icon}
              </Text>
              <Text variant="secondary">{row.word}</Text>
            </View>
            <Text variant="secondary" color="muted">
              {row.line}
            </Text>
          </View>
        ))}
        {duplicates ? <Text variant="secondary">{duplicates}</Text> : null}
      </Card>
    </>
  );
}

/** Nothing is read: say why, and give the one person who can change it the way to do so. */
function NoConsent({ business }: { business: Business }) {
  const { connection } = business;
  if (!connection.linked) return <Message title={c.notLinkedTitle} body={c.notLinkedBody} />;

  const withdrawn =
    connection.consentState === 'withdrawn_deleting' ? (
      <Message title={c.deletingTitle} body={c.deletingBody} />
    ) : connection.consentState === 'withdrawn_deleted' ? (
      <Message
        title={c.deletedTitle}
        body={connection.deletedAt ? c.deletedBody(formatDay(connection.deletedAt)) : ''}
      />
    ) : null;

  return (
    <>
      {withdrawn}
      {!connection.canManage ? (
        <Text>{c.askOwnerAccess(business.name)}</Text>
      ) : !connection.canGive || !supportContact() ? (
        <Text>{c.preparing}</Text>
      ) : withdrawn ? (
        <Button variant="ghost" label={c.buttons.giveAgain} onPress={() => router.push('/consent')} />
      ) : (
        <Card style={styles.card}>
          <Text variant="cardTitle" accessibilityRole="header">
            {c.giveTitle}
          </Text>
          <Text>{c.giveBody}</Text>
          <Button variant="primary" label={c.buttons.read} onPress={() => router.push('/consent')} />
        </Card>
      )}
    </>
  );
}

function Message({ title, body }: { title: string; body: string }) {
  return (
    <Card style={styles.card}>
      <Text variant="cardTitle" accessibilityRole="header">
        {title}
      </Text>
      <Text>{body}</Text>
    </Card>
  );
}

const styles = StyleSheet.create({
  card: { gap: space.sm },
  rows: { gap: space.lg },
  row: { gap: space.xs },
  rowTop: { flexDirection: 'row', alignItems: 'center', gap: space.sm },
  rowTitle: { flex: 1 },
});
