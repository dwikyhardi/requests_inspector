import { useSyncExternalStore } from 'react';
import { WebBackend } from './backend.ts';
import { ViewerModel } from './model.ts';

export const model = new ViewerModel(new WebBackend());

/**
 * Draws the component again when what `select` returns changed. It must return something the model
 * holds, or a string, number or boolean, and never a new list or object.
 */
export const useModel = <T,>(select: (model: ViewerModel) => T): T => useSyncExternalStore(model.subscribe, () => select(model));
