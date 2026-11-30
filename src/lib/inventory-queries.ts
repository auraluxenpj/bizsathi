import { queryOptions } from '@tanstack/react-query';
import { listBusinesses } from './business.functions';

// Business membership metadata is refreshed frequently enough to reflect role changes,
// while avoiding a second fetch during the same short navigation session.
export const businessQuery = queryOptions({
  queryKey: ['businesses'],
  queryFn: () => listBusinesses(),
  staleTime: 15_000,
});
