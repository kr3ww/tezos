export type GameKeys = "ArrowUp" | "ArrowDown" | "ArrowRight" | "ArrowLeft";

export type GameActions = Record<GameKeys, (state: GameState) => Promise<GameState>>;

export type PositionTile = { top: number; left: number };

export type TileContent = {
  position: PositionTile;
  value: number;
};

export type Row = Array<TileContent>;
export type Tablet = Array<Row>;

export type GameState = {
  dimension: number;
  tablet: Tablet;
  actions: GameActions;
  finished: boolean;
};

export type Score = {
  max_tile: number;
  elapsed_time: number;
};

export type LeaderBoardItem = { max_tile: number; elapsed_time: number; owner: string };

export type NamedLeaderBoardItem = {
  owner: string;
  name: string;
  max_tile: number;
  elapsed_time: number;
};
