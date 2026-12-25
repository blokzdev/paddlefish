/// The months as people write them in the languages of the app, in full and shortened. For regular expressions that
/// don't mind capitals.
const months = [
  'jan(?:uary|uar|vier|v|eiro|uari)?|ene(?:ro)?|gen(?:naio)?|stycz(?:nia|e[ńn])|sty|ocak|oca|j[äa]n(?:ner)?',
  'feb(?:ruary|ruar|brero|rero|braio|ruari)?|f[ée]v(?:rier|ereiro)?|lut(?:ego|y)?|[şs]ub(?:at)?',
  'mar(?:ch|zo|s|[çc]o|ca|et|t)?|m[äa]rz|maart|mrt|marzec',
  'apr(?:il|ile)?|abr(?:il)?|avr(?:il)?|kwi(?:etnia|ecie[ńn])?|nis(?:an)?',
  'may(?:o|[ıi]s)?|mai(?:o)?|mag(?:gio)?|mei|maja?',
  'june?|junio?|junho|juin|juni|giu(?:gno)?|cze(?:rwca|rwiec)?|haz(?:iran)?',
  'july?|julio?|julho|juil(?:let)?|juli|lug(?:lio)?|lip(?:ca|iec)?|tem(?:muz)?',
  'aug(?:ust|ustus)?|ago(?:sto)?|ao[ûu]t|sie(?:rpnia|rpie[ńn])?|agt|agustus|a[ğg]u(?:stos)?',
  'sept?(?:ember|iembre|tembre|tiembre)?|set(?:embro|tembre)?|wrz(?:e[śs]nia|esie[ńn])?|eyl(?:[üu]l)?',
  'oct(?:ober|ubre|obre)?|okt(?:ober)?|out(?:ubro)?|ott(?:obre)?|pa[źz](?:dziernika|dziernik)?|eki(?:m)?',
  'nov(?:ember|iembre|embre|embro)?|lis(?:topada|topad)?|kas(?:[ıi]m)?',
  'dec(?:ember|embre)?|d[ée]c(?:embre)?|dic(?:iembre|embre)?|dez(?:ember|embro)?|des(?:ember)?|gru(?:dnia|dzie[ńn])?|ara(?:l[ıi]k)?',
];
