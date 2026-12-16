/** US state normalization (display options for the State filter). The SQL function
 * normalize_state (lib/data/classification-filters.sql) holds the same mapping. */
export const US_STATES: { code: string; name: string }[] = [
  {
    "code": "AL",
    "name": "Alabama"
  },
  {
    "code": "AK",
    "name": "Alaska"
  },
  {
    "code": "AZ",
    "name": "Arizona"
  },
  {
    "code": "AR",
    "name": "Arkansas"
  },
  {
    "code": "CA",
    "name": "California"
  },
  {
    "code": "CO",
    "name": "Colorado"
  },
  {
    "code": "CT",
    "name": "Connecticut"
  },
  {
    "code": "DE",
    "name": "Delaware"
  },
  {
    "code": "DC",
    "name": "District of Columbia"
  },
  {
    "code": "FL",
    "name": "Florida"
  },
  {
    "code": "GA",
    "name": "Georgia"
  },
  {
    "code": "HI",
    "name": "Hawaii"
  },
  {
    "code": "ID",
    "name": "Idaho"
  },
  {
    "code": "IL",
    "name": "Illinois"
  },
  {
    "code": "IN",
    "name": "Indiana"
  },
  {
    "code": "IA",
    "name": "Iowa"
  },
  {
    "code": "KS",
    "name": "Kansas"
  },
  {
    "code": "KY",
    "name": "Kentucky"
  },
  {
    "code": "LA",
    "name": "Louisiana"
  },
  {
    "code": "ME",
    "name": "Maine"
  },
  {
    "code": "MD",
    "name": "Maryland"
  },
  {
    "code": "MA",
    "name": "Massachusetts"
  },
  {
    "code": "MI",
    "name": "Michigan"
  },
  {
    "code": "MN",
    "name": "Minnesota"
  },
  {
    "code": "MS",
    "name": "Mississippi"
  },
  {
    "code": "MO",
    "name": "Missouri"
  },
  {
    "code": "MT",
    "name": "Montana"
  },
  {
    "code": "NE",
    "name": "Nebraska"
  },
  {
    "code": "NV",
    "name": "Nevada"
  },
  {
    "code": "NH",
    "name": "New Hampshire"
  },
  {
    "code": "NJ",
    "name": "New Jersey"
  },
  {
    "code": "NM",
    "name": "New Mexico"
  },
  {
    "code": "NY",
    "name": "New York"
  },
  {
    "code": "NC",
    "name": "North Carolina"
  },
  {
    "code": "ND",
    "name": "North Dakota"
  },
  {
    "code": "OH",
    "name": "Ohio"
  },
  {
    "code": "OK",
    "name": "Oklahoma"
  },
  {
    "code": "OR",
    "name": "Oregon"
  },
  {
    "code": "PA",
    "name": "Pennsylvania"
  },
  {
    "code": "RI",
    "name": "Rhode Island"
  },
  {
    "code": "SC",
    "name": "South Carolina"
  },
  {
    "code": "SD",
    "name": "South Dakota"
  },
  {
    "code": "TN",
    "name": "Tennessee"
  },
  {
    "code": "TX",
    "name": "Texas"
  },
  {
    "code": "UT",
    "name": "Utah"
  },
  {
    "code": "VT",
    "name": "Vermont"
  },
  {
    "code": "VA",
    "name": "Virginia"
  },
  {
    "code": "WA",
    "name": "Washington"
  },
  {
    "code": "WV",
    "name": "West Virginia"
  },
  {
    "code": "WI",
    "name": "Wisconsin"
  },
  {
    "code": "WY",
    "name": "Wyoming"
  }
];

const MAP: Record<string, string> = {"al":"AL","alabama":"AL","ak":"AK","alaska":"AK","az":"AZ","arizona":"AZ","ar":"AR","arkansas":"AR","ca":"CA","california":"CA","co":"CO","colorado":"CO","ct":"CT","connecticut":"CT","de":"DE","delaware":"DE","dc":"DC","district of columbia":"DC","fl":"FL","florida":"FL","ga":"GA","georgia":"GA","hi":"HI","hawaii":"HI","id":"ID","idaho":"ID","il":"IL","illinois":"IL","in":"IN","indiana":"IN","ia":"IA","iowa":"IA","ks":"KS","kansas":"KS","ky":"KY","kentucky":"KY","la":"LA","louisiana":"LA","me":"ME","maine":"ME","md":"MD","maryland":"MD","ma":"MA","massachusetts":"MA","mi":"MI","michigan":"MI","mn":"MN","minnesota":"MN","ms":"MS","mississippi":"MS","mo":"MO","missouri":"MO","mt":"MT","montana":"MT","ne":"NE","nebraska":"NE","nv":"NV","nevada":"NV","nh":"NH","new hampshire":"NH","nj":"NJ","new jersey":"NJ","nm":"NM","new mexico":"NM","ny":"NY","new york":"NY","nc":"NC","north carolina":"NC","nd":"ND","north dakota":"ND","oh":"OH","ohio":"OH","ok":"OK","oklahoma":"OK","or":"OR","oregon":"OR","pa":"PA","pennsylvania":"PA","ri":"RI","rhode island":"RI","sc":"SC","south carolina":"SC","sd":"SD","south dakota":"SD","tn":"TN","tennessee":"TN","tx":"TX","texas":"TX","ut":"UT","utah":"UT","vt":"VT","vermont":"VT","va":"VA","virginia":"VA","wa":"WA","washington":"WA","wv":"WV","west virginia":"WV","wi":"WI","wisconsin":"WI","wy":"WY","wyoming":"WY","washington dc":"DC","washington d.c.":"DC","d.c.":"DC"};

/** Two-letter US state code from a code or full name; null when unknown. */
export function normalizeState(raw: string | null | undefined): string | null {
  if (!raw) return null;
  return MAP[raw.trim().toLowerCase().replace(/s+/g, " ")] ?? null;
}

export function stateLabel(code: string): string {
  return US_STATES.find((s) => s.code === code)?.name ?? code;
}
