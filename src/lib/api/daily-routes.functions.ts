import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { runPhase5Test } from "./phase5-test.functions";
import { internalCalculateRouteKM } from "./routing.functions";

export const listDailyRoutes = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { date: string; supervisorId?: string; technicianId?: string; city?: string; routeStatus?: string; geoStatus?: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    
    // Join logic to get all technicians and their routes for the day
    let query = supabase
      .from('technicians')
      .select(`
        id,
        technician_name,
        operational_city,
        base_address_id,
        routes!left (
          id,
          status,
          total_km,
          calculated_distance_meters,
          total_operational_visits,
          updated_at,
          approved_at,
          locked_at
        )
      `)
      .order('technician_name');

    if (data.technicianId) {
      query = query.eq('id', data.technicianId);
    }
    if (data.city) {
      query = query.eq('operational_city', data.city);
    }

    const { data: techs, error } = await query;
    if (error) throw error;

    // Filter routes by date manually or via query if possible
    // Since it's a left join, we need to filter the nested routes array or do a more complex query
    // Let's refine the query to be more efficient for routes on a specific date
    const { data: routesOnDate, error: routesError } = await supabase
      .from('routes')
      .select(`
        *,
        technicians (id, technician_name, operational_city)
      `)
      .eq('route_date', data.date);
    
    if (routesError) throw routesError;

    // We also need technicians who DON'T have a route yet but might have visits
    const { data: visitsOnDate } = await supabase
      .from('operational_visits')
      .select('technician_id')
      .eq('registration_date', data.date);
    
    const techIdsWithVisits = [...new Set(visitsOnDate?.map(v => v.technician_id) || [])];
    
    // Combine everything into a unified list
    const results = techs.map(tech => {
      const route = routesOnDate?.find(r => r.technician_id === tech.id);
      const hasVisits = techIdsWithVisits.includes(tech.id);
      
      return {
        technician_id: tech.id,
        technician_name: tech.technician_name,
        city: tech.operational_city,
        route_id: route?.id || null,
        status: route?.status || (hasVisits ? 'PENDING' : 'NO_VISITS'),
        total_km: route?.total_km || 0,
        total_visits: route?.total_operational_visits || 0,
        updated_at: route?.updated_at || null,
        // Add more metadata as needed
      };
    });

    return results;
  });

export const getRouteDetails = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;

    const { data: route, error: routeErr } = await supabase
      .from('routes')
      .select(`
        *,
        technicians (id, technician_name, operational_city)
      `)
      .eq('id', data.routeId)
      .single();

    if (routeErr) throw routeErr;

    const { data: waypoints, error: wpErr } = await supabase
      .from('route_waypoints')
      .select(`
        *,
        operational_visits (
          id, 
          normalized_address, 
          destination_address, 
          work_order, 
          contract_number,
          start_time,
          end_time,
          addresses (
            id, 
            full_address, 
            city, 
            geocoding_city, 
            nominatim_city, 
            geocoding_status, 
            latitude, 
            longitude,
            audit_query
          )
        )
      `)
      .eq('route_id', data.routeId)
      .order('sequence_number', { ascending: true });

    if (wpErr) throw wpErr;

    return {
      route,
      waypoints
    };
  });

export const approveRoute = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    const { data: userData } = await supabase.auth.getUser();
    
    const { data: route } = await supabase.from('routes').select('calculated_distance_meters, calculated_duration_seconds').eq('id', data.routeId).single();

    const { error } = await supabase
      .from('routes')
      .update({
        status: 'LOCKED',
        approved_distance_meters: route?.calculated_distance_meters,
        approved_duration_seconds: route?.calculated_duration_seconds,
        approved_by_id: userData.user?.id,
        approved_by_name: userData.user?.email, // Using email as name for now
        approved_at: new Date().toISOString(),
        locked_by_id: userData.user?.id,
        locked_by_name: userData.user?.email,
        locked_at: new Date().toISOString()
      })
      .eq('id', data.routeId);

    if (error) throw error;
    return { success: true };
  });

export const excludeWaypoint = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { waypointId: string; reason: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    const { error } = await supabase
      .from('route_waypoints')
      .update({
        is_excluded: true,
        exclusion_reason: data.reason
      })
      .eq('id', data.waypointId);
    
    if (error) throw error;
    return { success: true };
  });

export const reorderWaypoints = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string; waypoints: { id: string, sequence_number: number }[] }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    
    for (const wp of data.waypoints) {
      await supabase
        .from('route_waypoints')
        .update({ 
          sequence_number: wp.sequence_number,
          manually_reordered: true 
        })
        .eq('id', wp.id);
    }

    await supabase
      .from('routes')
      .update({ status: 'MANUALLY_ADJUSTED' })
      .eq('id', data.routeId);

    return { success: true };
  });
