import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { getMyProfile, type UserProfileRow } from "@/lib/api/user-management.functions";

export function useCurrentProfile() {
  const fn = useServerFn(getMyProfile);
  return useQuery<UserProfileRow | null>({
    queryKey: ["current-user-profile"],
    queryFn: () => fn(),
    staleTime: 60_000,
  });
}
