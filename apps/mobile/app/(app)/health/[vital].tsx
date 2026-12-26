import { useLocalSearchParams } from 'expo-router';

import { VitalScreen } from '../../../src/features/health/VitalScreen';

/** A vital's page (route `/health/<vital>`, 05b). The address holds only the vital's name. */
export default function VitalRoute() {
  const { vital } = useLocalSearchParams<{ vital?: string | string[] }>();
  return <VitalScreen vital={typeof vital === 'string' ? vital : ''} />;
}
