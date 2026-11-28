import { router } from "@inertiajs/react";
import { useCallback, useMemo, useRef, useState } from "react";

export type FormErrors<T extends Record<string, unknown>> = Partial<Record<keyof T, string>>;

export interface UseArvoFormOptions<T extends Record<string, unknown>> {
  validate?: (values: T) => FormErrors<T>;
  onSuccess?: () => void;
  onError?: (errors: FormErrors<T>) => void;
  submitImpl?: (
    method: "get" | "post" | "put" | "patch" | "delete",
    url: string,
    values: T,
    callbacks: {
      onSuccess: () => void;
      onError: (errors: Record<string, string>) => void;
      onFinish: () => void;
    },
  ) => void;
}

export interface UseArvoFormResult<T extends Record<string, unknown>> {
  data: T;
  setData: (<K extends keyof T>(key: K, value: T[K]) => void) & ((values: T) => void);
  errors: FormErrors<T>;
  setError: (key: keyof T, message: string) => void;
  clearErrors: (...keys: Array<keyof T>) => void;
  processing: boolean;
  isDirty: boolean;
  recentlySuccessful: boolean;
  submit: (
    method: "get" | "post" | "put" | "patch" | "delete",
    url: string,
    opts?: { preserveScroll?: boolean },
  ) => boolean;
  post: (url: string, opts?: { preserveScroll?: boolean }) => boolean;
  put: (url: string, opts?: { preserveScroll?: boolean }) => boolean;
  patch: (url: string, opts?: { preserveScroll?: boolean }) => boolean;
  reset: (...fields: Array<keyof T>) => void;
}

export function useArvoForm<T extends Record<string, unknown>>(
  initialValues: T,
  options: UseArvoFormOptions<T> = {},
): UseArvoFormResult<T> {
  const { validate, onSuccess, onError, submitImpl } = options;
  const initialRef = useRef<T>({ ...initialValues });
  const [data, setDataState] = useState<T>({ ...initialValues });
  const dataRef = useRef(data);
  dataRef.current = data;

  const [errors, setErrors] = useState<FormErrors<T>>({});
  const [processing, setProcessing] = useState(false);
  const [recentlySuccessful, setRecentlySuccessful] = useState(false);

  const isDirty = useMemo(() => {
    return Object.keys(data).some((k) => data[k] !== initialRef.current[k]);
  }, [data]);

  const setData = useCallback(
    ((keyOrValues: keyof T | T, value?: T[keyof T]) => {
      if (typeof keyOrValues === "object" && keyOrValues !== null) {
        setDataState({ ...keyOrValues });
      } else {
        setDataState((prev) => ({ ...prev, [keyOrValues]: value }));
      }
    }) as UseArvoFormResult<T>["setData"],
    [],
  );

  const setError = useCallback((key: keyof T, message: string) => {
    setErrors((prev) => ({ ...prev, [key]: message }));
  }, []);

  const clearErrors = useCallback((...keys: Array<keyof T>) => {
    if (keys.length === 0) {
      setErrors({});
      return;
    }
    setErrors((prev) => {
      const next = { ...prev };
      for (const k of keys) delete next[k];
      return next;
    });
  }, []);

  const reset = useCallback((...fields: Array<keyof T>) => {
    if (fields.length === 0) {
      setDataState({ ...initialRef.current });
      return;
    }
    setDataState((prev) => {
      const next = { ...prev };
      for (const f of fields) next[f] = initialRef.current[f];
      return next;
    });
  }, []);

  const submit = useCallback(
    (
      method: "get" | "post" | "put" | "patch" | "delete",
      url: string,
      opts?: { preserveScroll?: boolean },
    ): boolean => {
      const snapshot = dataRef.current;
      if (validate) {
        const clientErrors = validate(snapshot);
        const hasErrors = Object.values(clientErrors).some(
          (msg) => typeof msg === "string" && msg.length > 0,
        );
        if (hasErrors) {
          setErrors(clientErrors);
          onError?.(clientErrors);
          return false;
        }
      }

      setProcessing(true);
      setErrors({});
      setRecentlySuccessful(false);

      const handleSuccess = () => {
        setRecentlySuccessful(true);
        onSuccess?.();
      };
      const handleError = (serverErrors: Record<string, string>) => {
        const typed = serverErrors as FormErrors<T>;
        setErrors(typed);
        onError?.(typed);
      };
      const handleFinish = () => {
        setProcessing(false);
      };

      if (submitImpl) {
        submitImpl(method, url, snapshot, {
          onSuccess: handleSuccess,
          onError: handleError,
          onFinish: handleFinish,
        });
        return true;
      }

      router.visit(url, {
        method,
        data: snapshot as never,
        preserveScroll: opts?.preserveScroll ?? true,
        onSuccess: handleSuccess,
        onError: (errs) => handleError(errs as Record<string, string>),
        onFinish: handleFinish,
      });
      return true;
    },
    [onError, onSuccess, submitImpl, validate],
  );

  const post = useCallback(
    (url: string, opts?: { preserveScroll?: boolean }) => submit("post", url, opts),
    [submit],
  );
  const put = useCallback(
    (url: string, opts?: { preserveScroll?: boolean }) => submit("put", url, opts),
    [submit],
  );
  const patch = useCallback(
    (url: string, opts?: { preserveScroll?: boolean }) => submit("patch", url, opts),
    [submit],
  );

  return {
    data,
    setData,
    errors,
    setError,
    clearErrors,
    processing,
    isDirty,
    recentlySuccessful,
    submit,
    post,
    put,
    patch,
    reset,
  };
}
