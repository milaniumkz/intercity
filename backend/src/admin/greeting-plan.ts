export const messages = [["С наступающим 2027 годом! 🎄","Команда InterCity поздравляет вас с наступающим Новым годом! Желаем вам и вашим близким здоровья, радости и безопасных дорог. Спасибо, что были с нами в этом году!"],["С Новым 2027 годом! 🎉","Команда InterCity желает вам и вашим близким здоровья, радости и безопасных дорог. Пусть каждая поездка в новом году приближает вас к тем, кого вы ждёте!"]] as const;
// IANA 2026c zone.tab representative cities only. Reject ambiguous names and locations.
const ru = new Map<string,[string,number,number]>([
  ['Калининград', ['Europe/Kaliningrad', 54.7167, 20.5]],
  ['Москва', ['Europe/Moscow', 55.7558, 37.6178]],
  ['Киров', ['Europe/Kirov', 58.6, 49.65]],
  ['Волгоград', ['Europe/Volgograd', 48.7333, 44.4167]],
  ['Астрахань', ['Europe/Astrakhan', 46.35, 48.05]],
  ['Саратов', ['Europe/Saratov', 51.5667, 46.0333]],
  ['Ульяновск', ['Europe/Ulyanovsk', 54.3333, 48.4]],
  ['Самара', ['Europe/Samara', 53.2, 50.15]],
  ['Екатеринбург', ['Asia/Yekaterinburg', 56.85, 60.6]],
  ['Омск', ['Asia/Omsk', 55.0, 73.4]],
  ['Новосибирск', ['Asia/Novosibirsk', 55.0333, 82.9167]],
  ['Барнаул', ['Asia/Barnaul', 53.3667, 83.75]],
  ['Томск', ['Asia/Tomsk', 56.5, 84.9667]],
  ['Новокузнецк', ['Asia/Novokuznetsk', 53.75, 87.1167]],
  ['Красноярск', ['Asia/Krasnoyarsk', 56.0167, 92.8333]],
  ['Иркутск', ['Asia/Irkutsk', 52.2667, 104.3333]],
  ['Чита', ['Asia/Chita', 52.05, 113.4667]],
  ['Якутск', ['Asia/Yakutsk', 62.0, 129.6667]],
  ['Хандыга', ['Asia/Khandyga', 62.6564, 135.5539]],
  ['Владивосток', ['Asia/Vladivostok', 43.1667, 131.9333]],
  ['Усть-Нера', ['Asia/Ust-Nera', 64.5603, 143.2267]],
  ['Магадан', ['Asia/Magadan', 59.5667, 150.8]],
  ['Южно-Сахалинск', ['Asia/Sakhalin', 46.9667, 142.7]],
  ['Среднеколымск', ['Asia/Srednekolymsk', 67.4667, 153.7167]],
  ['Петропавловск-Камчатский', ['Asia/Kamchatka', 53.0167, 158.65]],
  ['Анадырь', ['Asia/Anadyr', 64.75, 177.4833]],
]);
const kz = ['Asia/Almaty','Asia/Qyzylorda','Asia/Qostanay','Asia/Aqtobe','Asia/Aqtau','Asia/Atyrau','Asia/Oral'];
const zones = [...kz,...Array.from(ru.values(), x=>x[0])];
function local(t: number, timeZone: string) {
    return new Intl.DateTimeFormat('sv-SE',{timeZone,dateStyle:'short',timeStyle:'short',hourCycle:'h23'}).format(t);
}
const midnights = new Map(zones.map(zone=>{
    const candidates = Array.from({length:11},(_,i)=>Date.UTC(2026,11,31,12+i))
        .filter(t=>local(t,zone)==='2027-01-01 00:00');
    if(candidates.length!==1) return [zone,NaN] as const;
    return [zone,candidates[0]] as const;
}));
const astana=Date.UTC(2026,11,31,10);
export function windows(now: Date) {
    if([...midnights.values()].some(t=>!Number.isFinite(t))||local(astana,kz[0])!=='2026-12-31 15:00'||kz.some(z=>midnights.get(z)!==Date.UTC(2026,11,31,19)))
        throw Error('Update IANA tzdata');
    const slots = [
        {slot:'pre-31',purpose:'pre',localDate:'2026-12-31',due:new Date(astana)},
        ...[...new Set(midnights.values())].sort().map(t=>({
            slot:'ny-'+t,purpose:'ny',localDate:'2027-01-01',due:new Date(t)
        }))
    ].filter(w=>w.due>now);
    if(local(+now,kz[0]).startsWith('2026-12-30'))
        slots.unshift({slot:'pre-30',purpose:'pre',localDate:'2026-12-30',due:now});
    return slots;
}
export function deadline(w:{due:Date,slot:string}) {
    return Math.min(+w.due+60000,w.slot==='pre-30'?Date.UTC(2026,11,30,19):Infinity);
}
type City={countryCode:string,name:string,lat:number,lng:number};
export function midnight(city:City|null, profileZone?:string) {
    if(!city) return null;
    const cc=city.countryCode;
    if(profileZone && midnights.has(profileZone) && (cc==='KZ'?kz.includes(profileZone):cc==='RU'&&!kz.includes(profileZone)))
        return midnights.get(profileZone);
    if(cc==='KZ' && city.name.trim() && city.lat>=40 && city.lat<=56 && city.lng>=46 && city.lng<=88)
        return midnights.get(kz[0]); // Common instant, no invented local zone.
    const match=ru.get(city.name.trim());
    if(cc!=='RU'||!match||Math.abs(match[1]-city.lat)>.15||Math.abs(match[2]-city.lng)>.2) return null;
    return midnights.get(match[0]);
}
export function reserved(title:string,body:string) {
    return messages.some(([t,b])=>title===t||body===b);
}
