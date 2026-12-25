import { useLocalSearchParams } from 'expo-router';

import { ActionScreen } from '../../../src/features/actions/ActionScreen';

/** The "Why?" page of one card (route `/action/<type>`, 06b); the address holds the card type only. */
export default function ActionRoute() {
  const { type } = useLocalSearchParams<{ type?: string | string[] }>();
  return <ActionScreen slug={typeof type === 'string' ? type : ''} />;
}
