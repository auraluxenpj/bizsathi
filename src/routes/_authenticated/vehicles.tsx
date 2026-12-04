import { createFileRoute } from '@tanstack/react-router';
import { VehicleWorkspace } from '@/components/vehicle-workspace';
import { pageHead } from '@/lib/head';

export const Route = createFileRoute('/_authenticated/vehicles')({
  head: () => pageHead('Vehicle Management', 'Manage business vehicles, drivers, trips, fuel, EV charging, operating costs and vehicle loans.'),
  component: VehicleWorkspace,
});
