import { useEffect, useState } from "react";
import { Alert, StyleSheet, Text, View } from "react-native";
import { actionWords, dismissWords } from "../../lib/sharedWords";
import { useNavigation, watchPageFailure } from "../../state/browse/hooks";
import { retryPageByPerson, retryWhenOnline, visitDespiteCertificate } from "../../state/page/actions";
import { certificateVisitToken, failureIcon, retriesWhenOnline, UNTRUSTED_DETAILS, VISIT_ANYWAY, type FailureIcon } from "../../state/page/pageFailure";
import { ActionButton, failureLayout, font, space, Symbol, useTheme, type SymbolName } from "../ui";
import { failureRetry } from "./pageStateTokens";

const ICONS: Record<FailureIcon, SymbolName> = { crashed: "exclamationmarkTriangle", offline: "wifiSlash", network: "globe" };

function confirmVisit(tabId: string, token: string) {
  Alert.alert(VISIT_ANYWAY.title, VISIT_ANYWAY.message, [
    { text: dismissWords.cancel, style: "cancel" },
    { text: VISIT_ANYWAY.confirm, style: "destructive", onPress: () => visitDespiteCertificate(tabId, token) },
  ]);
}

export function PageFailureView({ tabId }: { tabId: string }) {
  const theme = useTheme();
  const live = useNavigation(tabId, (n) => n?.failure ?? null);
  const isLoading = useNavigation(tabId, (n) => n?.isLoading ?? false);
  const [failure, setFailure] = useState(live);
  const [details, setDetails] = useState(false);
  useEffect(() => watchPageFailure(tabId, setFailure), [tabId]);
  useEffect(() => setDetails(false), [failure]);
  const waitsForNetwork = live ? retriesWhenOnline(live) : false;
  useEffect(() => (waitsForNetwork ? retryWhenOnline(tabId) : undefined), [waitsForNetwork, tabId]);
  if (!failure) return null;
  const visitToken = certificateVisitToken(failure);
  return (
    <View testID="pageFailure" style={[StyleSheet.absoluteFill, styles.column, { backgroundColor: theme.appSurface }]}>
      <View testID="pageFailureIcon" style={styles.icon}>
        <Symbol name={ICONS[failureIcon(failure)]} size={failureRetry.iconBox} color={theme.secondaryLabel} />
      </View>
      <Text accessibilityRole="header" style={[font.title3, styles.bold, styles.text, { color: theme.label }]}>
        {failure.title}
      </Text>
      <Text style={[font.subheadline, styles.text, { color: theme.secondaryLabel }]}>{failure.message}</Text>
      <View style={styles.retry}>
        <ActionButton testID="pageFailureRetry" title={actionWords.tryAgain} variant={failureRetry.variant} tone="neutral" size={failureRetry.size} capsule busy={isLoading} onPress={() => retryPageByPerson(tabId)} />
      </View>
      {visitToken ? (
        details ? (
          <>
            <Text style={[font.footnote, styles.text, { color: theme.secondaryLabel }]}>{UNTRUSTED_DETAILS}</Text>
            <ActionButton testID="pageFailureVisit" title={VISIT_ANYWAY.confirm} variant="plain" tone="neutral" size={failureRetry.size} onPress={() => confirmVisit(tabId, visitToken)} />
          </>
        ) : (
          <ActionButton testID="pageFailureDetails" title="Show Details" variant="plain" tone="neutral" size={failureRetry.size} onPress={() => setDetails(true)} />
        )
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  column: { alignItems: "center", justifyContent: "center", gap: space.s, paddingHorizontal: space.huge },
  icon: { width: failureLayout.icon, height: failureLayout.icon, alignItems: "center", justifyContent: "center", overflow: "visible", marginBottom: space.xs },
  bold: { fontWeight: "600" },
  text: { textAlign: "center", maxWidth: failureLayout.textWidth },
  retry: { marginTop: space.m },
});
